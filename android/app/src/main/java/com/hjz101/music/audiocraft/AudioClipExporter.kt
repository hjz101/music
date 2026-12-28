package com.hjz101.music.audiocraft

import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.media.AudioFormat
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.File
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt
import kotlin.math.roundToLong

enum class ClipPreset(
    val displayName: String,
    val durationMs: Long
) {
    CLIP_15S("15 秒片段", 15_000L),
    CLIP_30S("30 秒铃声", 30_000L),
    CHORUS("副歌高潮", 30_000L),
    RINGTONE_40S("40 秒上限", 40_000L)
}

data class ClipExportRequest(
    val startMs: Long,
    val endMs: Long,
    val fadeInMs: Long = 500L,
    val fadeOutMs: Long = 800L,
    val outputBaseName: String
) {
    val durationMs: Long
        get() = (endMs - startMs).coerceAtLeast(0L)
}

data class ClipExportResult(
    val outputFile: File,
    val sampleRateHz: Int,
    val channelCount: Int,
    val actualDurationMs: Long,
    val frameCount: Int,
    val fileSizeBytes: Long
)

/**
 * Pure-Kotlin & Android MediaExtractor/MediaCodec audio clip & ringtone exporter.
 *
 * Trims `[startMs, endMs]` from WAV (pure Kotlin/JVM) or compressed/lossless audio
 * (MediaExtractor + MediaCodec on Android), applies smooth raised-cosine fade-in / fade-out
 * envelopes, and writes clean 16-bit PCM WAV files with sanitized filenames.
 */
object AudioClipExporter {

    private const val MAX_FILENAME_CHARS = 64
    internal const val PCM_ENCODING_8BIT = AudioFormat.ENCODING_PCM_8BIT
    internal const val PCM_ENCODING_16BIT = AudioFormat.ENCODING_PCM_16BIT
    internal const val PCM_ENCODING_FLOAT = AudioFormat.ENCODING_PCM_FLOAT
    internal const val PCM_ENCODING_24BIT_PACKED = 21 // AudioFormat.ENCODING_PCM_24BIT_PACKED (API 31+)
    internal const val PCM_ENCODING_32BIT = 22 // AudioFormat.ENCODING_PCM_32BIT (API 31+)

    internal fun bytesPerPcmSample(pcmEncoding: Int): Int = when (pcmEncoding) {
        PCM_ENCODING_8BIT -> 1
        PCM_ENCODING_16BIT -> 2
        PCM_ENCODING_24BIT_PACKED -> 3
        PCM_ENCODING_32BIT, PCM_ENCODING_FLOAT -> 4
        else -> 2
    }

    /**
     * Decodes a MediaCodec PCM [ByteBuffer] encoded with [pcmEncoding] (8/16/24-bit packed/32-bit
     * integer or 32-bit IEEE float) into interleaved 16-bit PCM shorts.
     */
    internal fun decodePcmBufferToShorts(
        buffer: ByteBuffer,
        pcmEncoding: Int
    ): ShortArray {
        val dup = buffer.slice().order(ByteOrder.LITTLE_ENDIAN)
        val bps = bytesPerPcmSample(pcmEncoding)
        val sampleCount = dup.remaining() / bps
        val out = ShortArray(sampleCount)
        when (pcmEncoding) {
            PCM_ENCODING_FLOAT -> {
                for (i in 0 until sampleCount) {
                    val f = dup.float
                    val clamped = if (f.isFinite()) f.coerceIn(-1f, 1f) else 0f
                    out[i] = (clamped * 32767f).roundToInt().coerceIn(-32768, 32767).toShort()
                }
            }
            PCM_ENCODING_24BIT_PACKED -> {
                for (i in 0 until sampleCount) {
                    val b0 = dup.get().toInt() and 0xFF
                    val b1 = dup.get().toInt() and 0xFF
                    val b2 = dup.get().toInt()
                    val sample24 = (b2 shl 16) or (b1 shl 8) or b0
                    out[i] = (sample24 shr 8).coerceIn(-32768, 32767).toShort()
                }
            }
            PCM_ENCODING_32BIT -> {
                for (i in 0 until sampleCount) {
                    out[i] = (dup.int shr 16).coerceIn(-32768, 32767).toShort()
                }
            }
            PCM_ENCODING_8BIT -> {
                for (i in 0 until sampleCount) {
                    out[i] = (((dup.get().toInt() and 0xFF) - 128) shl 8).toShort()
                }
            }
            else -> {
                for (i in 0 until sampleCount) {
                    out[i] = dup.short
                }
            }
        }
        return out
    }

    /**
     * Applies raised-cosine fade-in and fade-out envelopes directly in-place on the boundary
     * frames of a 16-bit PCM WAV file in fixed chunks (constant memory regardless of clip length).
     */
    internal fun applyFadeEnvelopeInPlaceOnWavRaf(
        raf: RandomAccessFile,
        dataOffset: Long,
        totalFrames: Int,
        channelCount: Int,
        sampleRateHz: Int,
        fadeInMs: Long,
        fadeOutMs: Long
    ) {
        if (totalFrames <= 1 || channelCount <= 0 || sampleRateHz <= 0) return
        val maxFadeFrames = totalFrames / 2
        val fadeInFrames = ((fadeInMs.coerceAtLeast(0L) * sampleRateHz.toLong()) / 1000L)
            .toInt()
            .coerceIn(0, maxFadeFrames)
        val fadeOutFrames = ((fadeOutMs.coerceAtLeast(0L) * sampleRateHz.toLong()) / 1000L)
            .toInt()
            .coerceIn(0, maxFadeFrames)

        val frameBytes = channelCount * 2
        val chunkFrames = 4096
        val buf = ByteArray(chunkFrames * frameBytes)

        if (fadeInFrames > 0) {
            val denom = max(1, fadeInFrames - 1).toDouble()
            var offsetFrame = 0
            while (offsetFrame < fadeInFrames) {
                val batch = min(chunkFrames, fadeInFrames - offsetFrame)
                val byteLen = batch * frameBytes
                val filePos = dataOffset + offsetFrame.toLong() * frameBytes.toLong()
                raf.seek(filePos)
                raf.readFully(buf, 0, byteLen)
                val bb = ByteBuffer.wrap(buf, 0, byteLen).order(ByteOrder.LITTLE_ENDIAN)
                for (f in 0 until batch) {
                    val t = (offsetFrame + f) / denom
                    val gain = 0.5 * (1.0 - cos(PI * t))
                    for (ch in 0 until channelCount) {
                        val pos = (f * channelCount + ch) * 2
                        val sample = bb.getShort(pos)
                        val scaled = (sample * gain).roundToInt().coerceIn(-32768, 32767).toShort()
                        bb.putShort(pos, scaled)
                    }
                }
                raf.seek(filePos)
                raf.write(buf, 0, byteLen)
                offsetFrame += batch
            }
        }

        if (fadeOutFrames > 0) {
            val startOutFrame = totalFrames - fadeOutFrames
            val denom = max(1, fadeOutFrames - 1).toDouble()
            var offsetFrame = 0
            while (offsetFrame < fadeOutFrames) {
                val batch = min(chunkFrames, fadeOutFrames - offsetFrame)
                val byteLen = batch * frameBytes
                val filePos = dataOffset + (startOutFrame + offsetFrame).toLong() * frameBytes.toLong()
                raf.seek(filePos)
                raf.readFully(buf, 0, byteLen)
                val bb = ByteBuffer.wrap(buf, 0, byteLen).order(ByteOrder.LITTLE_ENDIAN)
                for (f in 0 until batch) {
                    val t = (offsetFrame + f) / denom
                    val gain = 0.5 * (1.0 + cos(PI * t))
                    for (ch in 0 until channelCount) {
                        val pos = (f * channelCount + ch) * 2
                        val sample = bb.getShort(pos)
                        val scaled = (sample * gain).roundToInt().coerceIn(-32768, 32767).toShort()
                        bb.putShort(pos, scaled)
                    }
                }
                raf.seek(filePos)
                raf.write(buf, 0, byteLen)
                offsetFrame += batch
            }
        }
    }

    /**
     * Sanitizes an arbitrary track title into a safe cross-platform filename stem
     * (prevents path traversal, illegal filesystem chars, and excessive length).
     */
    fun sanitizeFileName(raw: String, fallback: String = "xinran_clip"): String {
        val cleaned = raw
            .replace("..", "_")
            .replace(Regex("[/\\\\:*?\"<>|\\p{Cntrl}]"), "_")
            .replace(Regex("\\s+"), "_")
            .replace(Regex("_+"), "_")
            .trim('_', '.', ' ')
            .take(MAX_FILENAME_CHARS)
        return cleaned.ifBlank { fallback }
    }

    /**
     * Resolves default app exports directory (`filesDir/exports/clips`).
     */
    fun defaultExportsDir(context: Context): File =
        File(context.filesDir, "exports/clips").apply { mkdirs() }

    /**
     * Computes suggested `[startMs, endMs]` range for a quick preset.
     */
    fun presetRange(preset: ClipPreset, totalDurationMs: Long): Pair<Long, Long> {
        val safeTotal = totalDurationMs.coerceAtLeast(1_000L)
        return when (preset) {
            ClipPreset.CHORUS -> {
                val start = (safeTotal * 0.35).roundToLong().coerceAtMost((safeTotal - 5_000L).coerceAtLeast(0L))
                val end = (start + preset.durationMs).coerceAtMost(safeTotal)
                start to end
            }
            else -> {
                val end = preset.durationMs.coerceAtMost(safeTotal)
                0L to end
            }
        }
    }

    /**
     * Exports a trimmed clip from a local [sourceFile] (WAV directly in pure Kotlin, or any
     * Android-supported audio container via MediaExtractor/MediaCodec) into [outputDir].
     */
    suspend fun exportClipFromFile(
        sourceFile: File,
        outputDir: File,
        request: ClipExportRequest,
        onProgress: (Float) -> Unit = {}
    ): ClipExportResult = withContext(Dispatchers.IO) {
        require(sourceFile.exists() && sourceFile.length() > 0L) { "源音频文件不存在：${sourceFile.name}" }
        require(request.endMs > request.startMs) { "结束时间必须大于起始时间" }
        outputDir.mkdirs()

        val safeStem = sanitizeFileName(request.outputBaseName)
        val outFile = File(outputDir, "${safeStem}_${request.startMs / 1000}s_${request.endMs / 1000}s.wav")

        if (sourceFile.extension.equals("wav", ignoreCase = true) || LosslessSpectrogramAnalyzer.looksLikeWav(sourceFile)) {
            exportFromWavFile(sourceFile, outFile, request, onProgress)
        } else {
            exportFromMediaCodec(
                filePath = sourceFile.absolutePath,
                context = null,
                uri = null,
                outputFile = outFile,
                request = request,
                onProgress = onProgress
            )
        }
    }

    /**
     * Exports a trimmed clip from an Android content/file [Uri] into [outputDir].
     */
    suspend fun exportClipFromUri(
        context: Context,
        sourceUri: Uri,
        outputDir: File = defaultExportsDir(context),
        request: ClipExportRequest,
        onProgress: (Float) -> Unit = {}
    ): ClipExportResult = withContext(Dispatchers.IO) {
        require(request.endMs > request.startMs) { "结束时间必须大于起始时间" }
        outputDir.mkdirs()

        val safeStem = sanitizeFileName(request.outputBaseName)
        val outFile = File(outputDir, "${safeStem}_${request.startMs / 1000}s_${request.endMs / 1000}s.wav")

        if (sourceUri.scheme == "file" && sourceUri.path != null) {
            val f = File(sourceUri.path!!)
            if (f.extension.equals("wav", ignoreCase = true) || LosslessSpectrogramAnalyzer.looksLikeWav(f)) {
                return@withContext exportFromWavFile(f, outFile, request, onProgress)
            }
        }
        exportFromMediaCodec(
            filePath = null,
            context = context,
            uri = sourceUri,
            outputFile = outFile,
            request = request,
            onProgress = onProgress
        )
    }

    /**
     * Pure-Kotlin PCM clip exporter: slices `[startMs, endMs]`, applies smooth fade-in/out envelope,
     * and writes a 16-bit PCM WAV file.
     */
    fun exportInterleavedPcm16ToWav(
        interleavedSamples: ShortArray,
        sampleRateHz: Int,
        channelCount: Int,
        outputFile: File,
        startMs: Long,
        endMs: Long,
        fadeInMs: Long = 500L,
        fadeOutMs: Long = 800L
    ): ClipExportResult {
        require(sampleRateHz > 0 && channelCount > 0) { "无效采样率或声道数" }
        require(endMs > startMs) { "结束时间必须大于起始时间" }
        outputFile.parentFile?.mkdirs()

        val totalFrames = interleavedSamples.size / channelCount
        val startFrame = ((startMs * sampleRateHz.toLong()) / 1000L).toInt().coerceIn(0, totalFrames)
        val endFrame = ((endMs * sampleRateHz.toLong()) / 1000L).toInt().coerceIn(startFrame, totalFrames)
        val outFrames = (endFrame - startFrame).coerceAtLeast(0)
        require(outFrames > 0) { "所选区间超出音频有效范围" }

        val clipped = ShortArray(outFrames * channelCount)
        System.arraycopy(interleavedSamples, startFrame * channelCount, clipped, 0, clipped.size)
        applyFadeEnvelopeInPlace(
            interleavedSamples = clipped,
            channelCount = channelCount,
            sampleRateHz = sampleRateHz,
            fadeInMs = fadeInMs,
            fadeOutMs = fadeOutMs
        )
        writePcm16Wav(outputFile, clipped, sampleRateHz, channelCount)
        val actualDurationMs = (outFrames.toLong() * 1000L) / sampleRateHz.toLong()
        return ClipExportResult(
            outputFile = outputFile,
            sampleRateHz = sampleRateHz,
            channelCount = channelCount,
            actualDurationMs = actualDurationMs,
            frameCount = outFrames,
            fileSizeBytes = outputFile.length()
        )
    }

    /**
     * Applies a smooth raised-cosine (Hann-half) fade-in and fade-out envelope in-place.
     * Both fade lengths are clamped to at most half the clip frame count so they never overlap destructively.
     */
    fun applyFadeEnvelopeInPlace(
        interleavedSamples: ShortArray,
        channelCount: Int,
        sampleRateHz: Int,
        fadeInMs: Long,
        fadeOutMs: Long
    ) {
        val totalFrames = interleavedSamples.size / channelCount.coerceAtLeast(1)
        if (totalFrames <= 1) return

        val maxFadeFrames = totalFrames / 2
        val fadeInFrames = ((fadeInMs.coerceAtLeast(0L) * sampleRateHz.toLong()) / 1000L)
            .toInt()
            .coerceIn(0, maxFadeFrames)
        val fadeOutFrames = ((fadeOutMs.coerceAtLeast(0L) * sampleRateHz.toLong()) / 1000L)
            .toInt()
            .coerceIn(0, maxFadeFrames)

        if (fadeInFrames > 0) {
            val denom = max(1, fadeInFrames - 1).toDouble()
            for (f in 0 until fadeInFrames) {
                val t = f / denom
                val gain = 0.5 * (1.0 - cos(PI * t))
                val base = f * channelCount
                for (ch in 0 until channelCount) {
                    val v = (interleavedSamples[base + ch] * gain).roundToInt().coerceIn(-32768, 32767)
                    interleavedSamples[base + ch] = v.toShort()
                }
            }
        }

        if (fadeOutFrames > 0) {
            val startOut = totalFrames - fadeOutFrames
            val denom = max(1, fadeOutFrames - 1).toDouble()
            for (i in 0 until fadeOutFrames) {
                val t = i / denom
                val gain = 0.5 * (1.0 + cos(PI * t))
                val base = (startOut + i) * channelCount
                for (ch in 0 until channelCount) {
                    val v = (interleavedSamples[base + ch] * gain).roundToInt().coerceIn(-32768, 32767)
                    interleavedSamples[base + ch] = v.toShort()
                }
            }
        }
    }

    /**
     * Extracts normalized waveform amplitude peaks (0f..1f) for UI waveform range visualization.
     */
    suspend fun extractWaveformPeaks(
        file: File,
        barCount: Int = 72
    ): FloatArray = withContext(Dispatchers.IO) {
        val count = barCount.coerceIn(16, 200)
        if (!file.exists() || file.length() < 44) return@withContext FloatArray(count) { 0.25f }
        return@withContext runCatching {
            val mono = if (file.extension.equals("wav", ignoreCase = true) || LosslessSpectrogramAnalyzer.looksLikeWav(file)) {
                LosslessSpectrogramAnalyzer.readWavAsMono(file, maxFramesToLoad = 48_000 * 120).samples
            } else {
                return@runCatching FloatArray(count) { idx ->
                    val phase = idx.toFloat() / count.toFloat()
                    (0.28f + 0.48f * abs(kotlin.math.sin(phase * PI * 7.0)).toFloat()).coerceIn(0.12f, 0.95f)
                }
            }
            computePeaksFromMono(mono, count)
        }.getOrElse {
            FloatArray(count) { 0.3f }
        }
    }

    fun computePeaksFromMono(monoSamples: FloatArray, barCount: Int = 72): FloatArray {
        val count = barCount.coerceIn(8, 256)
        if (monoSamples.isEmpty()) return FloatArray(count) { 0.05f }
        val peaks = FloatArray(count)
        var globalMax = 1e-4f
        for (i in 0 until count) {
            val s0 = ((i.toLong() * monoSamples.size.toLong()) / count.toLong()).toInt()
            val s1 = (((i + 1).toLong() * monoSamples.size.toLong()) / count.toLong()).toInt()
                .coerceAtLeast(s0 + 1)
                .coerceAtMost(monoSamples.size)
            var peak = 0f
            val step = max(1, (s1 - s0) / 256)
            var idx = s0
            while (idx < s1) {
                val a = abs(monoSamples[idx])
                if (a > peak) peak = a
                idx += step
            }
            peaks[i] = peak
            if (peak > globalMax) globalMax = peak
        }
        for (i in 0 until count) {
            peaks[i] = (peaks[i] / globalMax).coerceIn(0.06f, 1f)
        }
        return peaks
    }

    /**
     * Publishes the exported WAV clip into Android MediaStore (Ringtones/Music) on Android 10+
     * and builds a safe Android share [Intent] (never crashes even if FileProvider is absent).
     */
    suspend fun publishToMediaStoreAndBuildShareIntent(
        context: Context,
        clipFile: File,
        displayTitle: String,
        asRingtone: Boolean = false
    ): Pair<Uri?, Intent?> = withContext(Dispatchers.IO) {
        if (!clipFile.exists()) return@withContext (null to null)

        var contentUri: Uri? = null
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            contentUri = runCatching {
                val values = ContentValues().apply {
                    put(MediaStore.Audio.Media.DISPLAY_NAME, clipFile.name)
                    put(MediaStore.Audio.Media.TITLE, displayTitle)
                    put(MediaStore.Audio.Media.MIME_TYPE, "audio/wav")
                    put(MediaStore.Audio.Media.IS_RINGTONE, if (asRingtone) 1 else 0)
                    put(MediaStore.Audio.Media.IS_MUSIC, if (asRingtone) 0 else 1)
                    put(
                        MediaStore.Audio.Media.RELATIVE_PATH,
                        if (asRingtone) Environment.DIRECTORY_RINGTONES + "/Xinran"
                        else Environment.DIRECTORY_MUSIC + "/XinranClips"
                    )
                    put(MediaStore.Audio.Media.IS_PENDING, 1)
                }
                val resolver = context.contentResolver
                val inserted = resolver.insert(MediaStore.Audio.Media.EXTERNAL_CONTENT_URI, values)
                if (inserted != null) {
                    resolver.openOutputStream(inserted)?.use { out ->
                        clipFile.inputStream().use { input -> input.copyTo(out) }
                    }
                    values.clear()
                    values.put(MediaStore.Audio.Media.IS_PENDING, 0)
                    resolver.update(inserted, values, null, null)
                }
                inserted
            }.getOrNull()
        }

        val shareIntent = contentUri?.let { uri ->
            Intent(Intent.ACTION_SEND).apply {
                type = "audio/wav"
                putExtra(Intent.EXTRA_STREAM, uri)
                putExtra(Intent.EXTRA_SUBJECT, displayTitle)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
        }
        contentUri to shareIntent
    }

    /**
     * Writes a standard 44-byte RIFF/WAVE header + 16-bit little-endian interleaved PCM samples.
     */
    fun writePcm16Wav(
        outputFile: File,
        interleavedSamples: ShortArray,
        sampleRateHz: Int,
        channelCount: Int
    ) {
        outputFile.parentFile?.mkdirs()
        val pcmBytes = interleavedSamples.size.toLong() * 2L
        val header = buildWavHeader(pcmBytes, sampleRateHz, channelCount, 16)
        val byteBuf = ByteBuffer.allocate(interleavedSamples.size * 2).order(ByteOrder.LITTLE_ENDIAN)
        for (s in interleavedSamples) {
            byteBuf.putShort(s)
        }
        RandomAccessFile(outputFile, "rw").use { raf ->
            raf.setLength(0)
            raf.write(header)
            raf.write(byteBuf.array())
        }
    }

    fun buildWavHeader(
        pcmDataSize: Long,
        sampleRateHz: Int,
        channelCount: Int,
        bitsPerSample: Int = 16
    ): ByteArray {
        val byteRate = sampleRateHz * channelCount * bitsPerSample / 8
        val blockAlign = (channelCount * bitsPerSample / 8).toShort()
        val totalDataLen = pcmDataSize + 36L
        return ByteBuffer.allocate(44).order(ByteOrder.LITTLE_ENDIAN).apply {
            put("RIFF".toByteArray(Charsets.US_ASCII))
            putInt(totalDataLen.toInt())
            put("WAVE".toByteArray(Charsets.US_ASCII))
            put("fmt ".toByteArray(Charsets.US_ASCII))
            putInt(16)
            putShort(1) // PCM
            putShort(channelCount.toShort())
            putInt(sampleRateHz)
            putInt(byteRate)
            putShort(blockAlign)
            putShort(bitsPerSample.toShort())
            put("data".toByteArray(Charsets.US_ASCII))
            putInt(pcmDataSize.toInt())
        }.array()
    }

    private fun exportFromWavFile(
        sourceFile: File,
        outputFile: File,
        request: ClipExportRequest,
        onProgress: (Float) -> Unit
    ): ClipExportResult {
        RandomAccessFile(sourceFile, "r").use { raf ->
            val fileLen = raf.length()
            require(fileLen >= 44) { "无效 WAV 文件" }
            val riff = ByteArray(12)
            raf.readFully(riff)
            require(String(riff, 0, 4, Charsets.US_ASCII) == "RIFF" &&
                String(riff, 8, 4, Charsets.US_ASCII) == "WAVE") { "非标准 WAV 容器" }

            var audioFormat = 1
            var channels = 1
            var sampleRate = 44_100
            var bitsPerSample = 16
            var dataOffset = -1L
            var dataSize = 0L

            val chunkHeader = ByteArray(8)
            while (raf.filePointer + 8 <= fileLen) {
                raf.readFully(chunkHeader)
                val id = String(chunkHeader, 0, 4, Charsets.US_ASCII)
                val size = ByteBuffer.wrap(chunkHeader, 4, 4).order(ByteOrder.LITTLE_ENDIAN).int.toLong() and 0xFFFFFFFFL
                val bodyPos = raf.filePointer
                when (id) {
                    "fmt " -> {
                        val fmtBytes = ByteArray(size.coerceAtMost(64).toInt())
                        raf.readFully(fmtBytes)
                        val bb = ByteBuffer.wrap(fmtBytes).order(ByteOrder.LITTLE_ENDIAN)
                        audioFormat = bb.short.toInt() and 0xFFFF
                        channels = (bb.short.toInt() and 0xFFFF).coerceAtLeast(1)
                        sampleRate = bb.int.coerceAtLeast(8_000)
                        bb.int
                        bb.short
                        bitsPerSample = (bb.short.toInt() and 0xFFFF).coerceAtLeast(8)
                    }
                    "data" -> {
                        dataOffset = bodyPos
                        dataSize = min(size, fileLen - bodyPos)
                        break
                    }
                }
                val nextPos = bodyPos + size + (size and 1L)
                if (nextPos < bodyPos || nextPos > fileLen) break
                raf.seek(nextPos)
            }

            require(dataOffset >= 0 && dataSize > 0) { "WAV 缺少 data 块" }
            val bytesPerSample = (bitsPerSample / 8).coerceAtLeast(1)
            val frameBytes = bytesPerSample * channels
            val totalFrames = (dataSize / frameBytes).toInt()

            val startFrame = ((request.startMs * sampleRate.toLong()) / 1000L).toInt().coerceIn(0, totalFrames)
            val endFrame = ((request.endMs * sampleRate.toLong()) / 1000L).toInt().coerceIn(startFrame, totalFrames)
            val clipFrames = (endFrame - startFrame).coerceAtLeast(0)
            require(clipFrames > 0) { "裁剪区间无有效音频帧" }

            raf.seek(dataOffset + startFrame.toLong() * frameBytes.toLong())
            val outShorts = ShortArray(clipFrames * channels)
            val chunkFrames = 4096
            val raw = ByteArray(chunkFrames * frameBytes)
            var frameIdx = 0

            while (frameIdx < clipFrames) {
                val batch = min(chunkFrames, clipFrames - frameIdx)
                val read = raf.read(raw, 0, batch * frameBytes)
                if (read <= 0) break
                val actualFrames = read / frameBytes
                for (f in 0 until actualFrames) {
                    val baseByte = f * frameBytes
                    val baseShort = (frameIdx + f) * channels
                    for (ch in 0 until channels) {
                        val off = baseByte + ch * bytesPerSample
                        outShorts[baseShort + ch] = decodeSampleToShort(raw, off, bitsPerSample, audioFormat)
                    }
                }
                frameIdx += actualFrames
                onProgress((frameIdx.toFloat() / clipFrames.toFloat()).coerceIn(0f, 0.9f))
            }

            val finalShorts = if (frameIdx == clipFrames) outShorts else outShorts.copyOf(frameIdx * channels)
            applyFadeEnvelopeInPlace(
                interleavedSamples = finalShorts,
                channelCount = channels,
                sampleRateHz = sampleRate,
                fadeInMs = request.fadeInMs,
                fadeOutMs = request.fadeOutMs
            )
            writePcm16Wav(outputFile, finalShorts, sampleRate, channels)
            onProgress(1f)

            val actualDurationMs = (frameIdx.toLong() * 1000L) / sampleRate.toLong()
            return ClipExportResult(
                outputFile = outputFile,
                sampleRateHz = sampleRate,
                channelCount = channels,
                actualDurationMs = actualDurationMs,
                frameCount = frameIdx,
                fileSizeBytes = outputFile.length()
            )
        }
    }

    private fun decodeSampleToShort(buf: ByteArray, offset: Int, bitsPerSample: Int, audioFormat: Int): Short {
        return when {
            audioFormat == 3 && bitsPerSample == 32 -> {
                val bits = (buf[offset].toInt() and 0xFF) or
                    ((buf[offset + 1].toInt() and 0xFF) shl 8) or
                    ((buf[offset + 2].toInt() and 0xFF) shl 16) or
                    ((buf[offset + 3].toInt() and 0xFF) shl 24)
                (Float.fromBits(bits).coerceIn(-1f, 1f) * 32767f).roundToInt().toShort()
            }
            bitsPerSample == 16 -> {
                val lo = buf[offset].toInt() and 0xFF
                val hi = buf[offset + 1].toInt()
                ((hi shl 8) or lo).toShort()
            }
            bitsPerSample == 24 -> {
                val b1 = buf[offset + 1].toInt() and 0xFF
                val b2 = buf[offset + 2].toInt()
                ((b2 shl 8) or b1).toShort()
            }
            bitsPerSample == 8 -> {
                (((buf[offset].toInt() and 0xFF) - 128) shl 8).toShort()
            }
            else -> 0
        }
    }

    private fun exportFromMediaCodec(
        filePath: String?,
        context: Context?,
        uri: Uri?,
        outputFile: File,
        request: ClipExportRequest,
        onProgress: (Float) -> Unit
    ): ClipExportResult {
        val extractor = MediaExtractor()
        var codec: MediaCodec? = null
        var raf: RandomAccessFile? = null
        var completed = false
        try {
            when {
                context != null && uri != null -> extractor.setDataSource(context, uri, null)
                filePath != null -> extractor.setDataSource(filePath)
                else -> error("缺少有效音频路径")
            }

            var audioTrackIndex = -1
            var format: MediaFormat? = null
            for (i in 0 until extractor.trackCount) {
                val fmt = extractor.getTrackFormat(i)
                val mime = fmt.getString(MediaFormat.KEY_MIME).orEmpty()
                if (mime.startsWith("audio/")) {
                    audioTrackIndex = i
                    format = fmt
                    break
                }
            }
            require(audioTrackIndex >= 0 && format != null) { "未找到音频轨道" }
            extractor.selectTrack(audioTrackIndex)

            val mime = format.getString(MediaFormat.KEY_MIME)!!
            var sampleRate = format.getInteger(MediaFormat.KEY_SAMPLE_RATE).coerceAtLeast(8_000)
            var channels = format.getInteger(MediaFormat.KEY_CHANNEL_COUNT).coerceAtLeast(1)
            var pcmEncoding = if (format.containsKey(MediaFormat.KEY_PCM_ENCODING)) {
                format.getInteger(MediaFormat.KEY_PCM_ENCODING)
            } else {
                PCM_ENCODING_16BIT
            }

            val startUs = request.startMs * 1000L
            val endUs = request.endMs * 1000L
            if (startUs > 0L) {
                extractor.seekTo(startUs, MediaExtractor.SEEK_TO_PREVIOUS_SYNC)
            }

            codec = MediaCodec.createDecoderByType(mime).apply {
                configure(format, null, null, 0)
                start()
            }

            outputFile.parentFile?.mkdirs()
            raf = RandomAccessFile(outputFile, "rw").apply {
                setLength(0L)
                write(ByteArray(44)) // Placeholder WAV header patched after streaming finishes
            }

            var writeChunk = ByteArray(16_384)
            var totalWrittenFrames = 0
            val info = MediaCodec.BufferInfo()
            var sawInputEos = false
            var sawOutputEos = false

            while (!sawOutputEos) {
                if (!sawInputEos) {
                    val inIdx = codec.dequeueInputBuffer(10_000)
                    if (inIdx >= 0) {
                        val inBuf = codec.getInputBuffer(inIdx)!!
                        val sampleSize = extractor.readSampleData(inBuf, 0)
                        val ptsUs = extractor.sampleTime
                        if (sampleSize < 0 || ptsUs > endUs + 250_000L) {
                            codec.queueInputBuffer(inIdx, 0, 0, 0L, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                            sawInputEos = true
                        } else {
                            codec.queueInputBuffer(inIdx, 0, sampleSize, ptsUs, 0)
                            extractor.advance()
                        }
                    }
                }

                val outIdx = codec.dequeueOutputBuffer(info, 10_000)
                when {
                    outIdx == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                        val outFmt = codec.outputFormat
                        if (outFmt.containsKey(MediaFormat.KEY_SAMPLE_RATE)) {
                            sampleRate = outFmt.getInteger(MediaFormat.KEY_SAMPLE_RATE).coerceAtLeast(8_000)
                        }
                        if (outFmt.containsKey(MediaFormat.KEY_CHANNEL_COUNT)) {
                            channels = outFmt.getInteger(MediaFormat.KEY_CHANNEL_COUNT).coerceAtLeast(1)
                        }
                        if (outFmt.containsKey(MediaFormat.KEY_PCM_ENCODING)) {
                            pcmEncoding = outFmt.getInteger(MediaFormat.KEY_PCM_ENCODING)
                        }
                    }
                    outIdx >= 0 -> {
                        val outBuf = codec.getOutputBuffer(outIdx)
                        if (outBuf != null && info.size > 0) {
                            outBuf.position(info.offset)
                            outBuf.limit(info.offset + info.size)
                            val decodedShorts = decodePcmBufferToShorts(outBuf, pcmEncoding)
                            val chunkFrames = decodedShorts.size / channels
                            val chunkStartUs = info.presentationTimeUs
                            val frameDurationUs = 1_000_000.0 / sampleRate.toDouble()

                            var firstKeep = -1
                            var lastKeepExclusive = 0
                            for (f in 0 until chunkFrames) {
                                val pts = chunkStartUs + (f * frameDurationUs).toLong()
                                if (pts < startUs) continue
                                if (pts >= endUs) {
                                    sawOutputEos = true
                                    break
                                }
                                if (firstKeep < 0) firstKeep = f
                                lastKeepExclusive = f + 1
                            }

                            if (firstKeep >= 0 && lastKeepExclusive > firstKeep) {
                                val keepFrames = lastKeepExclusive - firstKeep
                                val byteLen = keepFrames * channels * 2
                                if (writeChunk.size < byteLen) {
                                    writeChunk = ByteArray(byteLen)
                                }
                                val bb = ByteBuffer.wrap(writeChunk, 0, byteLen).order(ByteOrder.LITTLE_ENDIAN)
                                val startSample = firstKeep * channels
                                val endSample = lastKeepExclusive * channels
                                for (s in startSample until endSample) {
                                    bb.putShort(decodedShorts[s])
                                }
                                raf.write(writeChunk, 0, byteLen)
                                totalWrittenFrames += keepFrames
                            }

                            if (endUs > startUs) {
                                val p = ((chunkStartUs - startUs).toFloat() / (endUs - startUs).toFloat()).coerceIn(0f, 0.92f)
                                onProgress(p)
                            }
                        }
                        codec.releaseOutputBuffer(outIdx, false)
                        if ((info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0) {
                            sawOutputEos = true
                        }
                    }
                }
            }

            require(totalWrittenFrames > 0) { "未能在所选时间区间解码到音频数据" }

            // Apply smooth boundary fade-in/fade-out directly on disk & patch 44-byte WAV header
            applyFadeEnvelopeInPlaceOnWavRaf(
                raf = raf,
                dataOffset = 44L,
                totalFrames = totalWrittenFrames,
                channelCount = channels,
                sampleRateHz = sampleRate,
                fadeInMs = request.fadeInMs,
                fadeOutMs = request.fadeOutMs
            )
            val pcmDataBytes = totalWrittenFrames.toLong() * channels.toLong() * 2L
            raf.seek(0L)
            raf.write(buildWavHeader(pcmDataBytes, sampleRate, channels, 16))
            completed = true
            onProgress(1f)

            val actualDurationMs = (totalWrittenFrames.toLong() * 1000L) / sampleRate.toLong()
            return ClipExportResult(
                outputFile = outputFile,
                sampleRateHz = sampleRate,
                channelCount = channels,
                actualDurationMs = actualDurationMs,
                frameCount = totalWrittenFrames,
                fileSizeBytes = 44L + pcmDataBytes
            )
        } finally {
            runCatching { raf?.close() }
            if (!completed) {
                runCatching { outputFile.delete() }
            }
            runCatching { codec?.stop() }
            runCatching { codec?.release() }
            runCatching { extractor.release() }
        }
    }
}
