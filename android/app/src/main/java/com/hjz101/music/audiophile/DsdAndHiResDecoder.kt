package com.hjz101.music.audiophile

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import java.io.BufferedOutputStream
import java.io.File
import java.io.FileOutputStream
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.security.MessageDigest
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.roundToInt
import kotlin.math.sin
import kotlin.math.tanh

// ==================== DSD Domain Models ====================

@Serializable
enum class DsdContainerFormat(val label: String) {
    DSF("DSF"),
    DFF("DSDIFF")
}

@Serializable
enum class DsdRateTier(val label: String) {
    DSD64("DSD64"),
    DSD128("DSD128"),
    DSD256("DSD256"),
    DSD512("DSD512"),
    CUSTOM("DSD");

    companion object {
        fun fromSampleRate(sampleRate: Int): DsdRateTier = when (sampleRate) {
            2_822_400 -> DSD64
            5_644_800 -> DSD128
            11_289_600 -> DSD256
            22_579_200 -> DSD512
            else -> CUSTOM
        }
    }
}

@Serializable
enum class DsdTargetSampleRate(val hz: Int, val shortLabel: String, val displayName: String) {
    HZ_44100(44_100, "44.1 kHz", "44.1 kHz（省空间）"),
    HZ_88200(88_200, "88.2 kHz", "88.2 kHz（推荐 2×）"),
    HZ_176400(176_400, "176.4 kHz", "176.4 kHz（Hi-Res 4×）")
}

@Serializable
data class DsdDecodeOptions(
    val targetSampleRate: DsdTargetSampleRate = DsdTargetSampleRate.HZ_88200,
    val gainBoostDb: Double = 6.0,
    val softLimiterEnabled: Boolean = true,
    val outputFloat32Wav: Boolean = false // false -> 16-bit PCM WAV for maximum Android Media3 compatibility
) {
    fun clamped(): DsdDecodeOptions = copy(gainBoostDb = gainBoostDb.coerceIn(0.0, 6.0))
}

@Serializable
data class DsdMetadata(
    val container: DsdContainerFormat,
    val rateTier: DsdRateTier,
    val sampleRate: Int,
    val channels: Int,
    val bitsPerSample: Int,
    val lsbFirst: Boolean,
    val sampleCountPerChannel: Long,
    val blockSizePerChannel: Int,
    val audioDataOffset: Long,
    val audioDataLength: Long,
    val compressionType: String = "DSD ",
    val durationSec: Double,
    val title: String? = null,
    val artist: String? = null,
    val album: String? = null
) {
    val formatDisplayName: String get() = "${rateTier.label} (${container.label})"
    val isUncompressedDsd: Boolean get() = compressionType.trim().equals("DSD", ignoreCase = true)
}

data class DecodedPcmAudio(
    val channels: Array<FloatArray>,
    val sampleRate: Int
)

// ==================== Pure-Kotlin DSD64/128 Soft Decoder ====================

/**
 * Pure-Kotlin DSD64/128/256 (.dsf & .dff) header parser + 64-tap Blackman-Harris windowed-sinc
 * FIR 8×256 byte-LUT 1-bit PDM-to-PCM decimation soft-decoder writing cached WAV files.
 */
object NativeDsdSoftDecoder {
    private const val DSD_SILENCE_BYTE: Int = 0x69 // balanced alternating bits -> zero DC

    fun isDsdFile(file: File): Boolean =
        file.extension.lowercase() in setOf("dsf", "dff")

    fun inspectDsd(file: File): DsdMetadata? = runCatching {
        RandomAccessFile(file, "r").use { raf ->
            val fileSize = raf.length()
            if (fileSize < 28L) return null
            val magic = ByteArray(4)
            raf.readFully(magic)
            when (String(magic, Charsets.US_ASCII)) {
                "DSD " -> parseDsf(raf, fileSize)
                "FRM8" -> parseDff(raf, fileSize)
                else -> null
            }
        }
    }.getOrNull()

    fun parseDsdBytes(bytes: ByteArray): DsdMetadata? {
        val tmp = File.createTempFile("dsd-inspect-", ".dsd")
        return try {
            tmp.writeBytes(bytes)
            inspectDsd(tmp)
        } finally {
            tmp.delete()
        }
    }

    /**
     * Precomputes 8×256 = 2048 Float lookup table representing a 64-tap Blackman-Harris
     * windowed-sinc low-pass FIR filter applied directly to 8 consecutive 1-bit PDM bytes.
     */
    fun buildBlackmanHarrisLut(
        dsdSampleRate: Int,
        targetSampleRate: Int,
        lsbFirst: Boolean
    ): FloatArray {
        val tapCount = 64
        val halfOrder = (tapCount - 1) / 2.0
        val cutoffHz = min(targetSampleRate * 0.45, 28_000.0)
        val fcNorm = cutoffHz / dsdSampleRate.toDouble()

        val taps = DoubleArray(tapCount)
        var tapSum = 0.0
        for (n in 0 until tapCount) {
            val x = n - halfOrder
            val sinc = if (abs(x) < 1e-12) 2.0 * fcNorm else sin(2.0 * PI * fcNorm * x) / (PI * x)
            val phase = 2.0 * PI * n / (tapCount - 1)
            val window = 0.35875 - 0.48829 * cos(phase) + 0.14128 * cos(2.0 * phase) - 0.01168 * cos(3.0 * phase)
            val v = sinc * window
            taps[n] = v
            tapSum += v
        }
        if (abs(tapSum) > 1e-12) {
            val inv = 1.0 / tapSum
            for (n in 0 until tapCount) taps[n] *= inv
        }

        val lut = FloatArray(8 * 256)
        for (byteIdx in 0 until 8) {
            val baseOffset = byteIdx * 256
            val tapBase = byteIdx * 8
            for (byteVal in 0 until 256) {
                var acc = 0.0
                for (bit in 0 until 8) {
                    val isOne = if (lsbFirst) ((byteVal ushr bit) and 1) != 0 else ((byteVal ushr (7 - bit)) and 1) != 0
                    acc += (if (isOne) 1.0 else -1.0) * taps[tapBase + bit]
                }
                lut[baseOffset + byteVal] = acc.toFloat()
            }
        }
        return lut
    }

    /**
     * Streams 1-bit DSD64/128/256 decimation in fixed output chunks (~4096 frames), invoking
     * [onChunk] with per-channel float buffers and frame count so full tracks never allocate
     * multi-hundred-MB PCM arrays in RAM.
     */
    private fun decodeStreaming(
        sourceFile: File,
        options: DsdDecodeOptions,
        chunkFrames: Int = 4096,
        onChunk: (channelBuffers: Array<FloatArray>, frameCount: Int) -> Unit
    ): Pair<DsdMetadata, Int> {
        val opt = options.clamped()
        val meta = inspectDsd(sourceFile) ?: error("无法解析 DSD 文件头：${sourceFile.name}")
        require(meta.isUncompressedDsd) { "暂仅支持未压缩原始 DSD 流（当前：${meta.compressionType}）" }
        require(meta.channels in 1..6) { "不支持的 DSD 声道数：${meta.channels}" }

        val targetRate = opt.targetSampleRate.hz
        require(meta.sampleRate >= targetRate && meta.sampleRate % targetRate == 0) {
            "不支持的 DSD 采样率 ${meta.sampleRate} Hz -> $targetRate Hz"
        }
        val decimationRatio = meta.sampleRate / targetRate
        require(decimationRatio >= 8 && decimationRatio % 8 == 0) {
            "抽取倍数必须为 8 的整数倍（当前：$decimationRatio）"
        }
        val bytesPerPcmSample = decimationRatio / 8
        val lut = buildBlackmanHarrisLut(meta.sampleRate, targetRate, meta.lsbFirst)
        val linearGain = 10.0.pow(opt.gainBoostDb / 20.0).toFloat()

        val expectedOutFrames = (meta.sampleCountPerChannel / decimationRatio.toLong()).coerceAtLeast(1L)
        val dsfBlockFrames = if (meta.container == DsdContainerFormat.DSF) {
            (meta.blockSizePerChannel / bytesPerPcmSample) + 4
        } else {
            0
        }
        val bufCap = maxOf(chunkFrames, dsfBlockFrames).coerceAtLeast(256)
        val chunkBuffers = Array(meta.channels) { FloatArray(bufCap) }
        val chunkCounts = IntArray(meta.channels)
        val windows = Array(meta.channels) { IntArray(8) { DSD_SILENCE_BYTE } }
        val winPos = IntArray(meta.channels)
        val byteCounter = IntArray(meta.channels)
        val emittedFrames = LongArray(meta.channels)

        fun flushReadyFrames() {
            val ready = chunkCounts.minOrNull() ?: 0
            if (ready <= 0) return
            onChunk(chunkBuffers, ready)
            for (ch in 0 until meta.channels) {
                val rem = chunkCounts[ch] - ready
                if (rem > 0) {
                    System.arraycopy(chunkBuffers[ch], ready, chunkBuffers[ch], 0, rem)
                }
                chunkCounts[ch] = rem
            }
        }

        fun pushDsdByte(ch: Int, unsignedByte: Int) {
            if (emittedFrames[ch] >= expectedOutFrames) return
            val w = windows[ch]
            val pos = winPos[ch]
            w[pos] = unsignedByte and 0xFF
            winPos[ch] = (pos + 1) and 7
            val nextCount = byteCounter[ch] + 1
            if (nextCount >= bytesPerPcmSample) {
                byteCounter[ch] = 0
                val oldest = winPos[ch]
                val raw = lut[w[oldest and 7]] +
                    lut[256 + w[(oldest + 1) and 7]] +
                    lut[512 + w[(oldest + 2) and 7]] +
                    lut[768 + w[(oldest + 3) and 7]] +
                    lut[1024 + w[(oldest + 4) and 7]] +
                    lut[1280 + w[(oldest + 5) and 7]] +
                    lut[1536 + w[(oldest + 6) and 7]] +
                    lut[1792 + w[(oldest + 7) and 7]]
                val scaled = applyGainAndLimit(raw, linearGain, opt.softLimiterEnabled)
                val idx = chunkCounts[ch]
                if (idx >= chunkBuffers[ch].size) {
                    chunkBuffers[ch] = chunkBuffers[ch].copyOf(chunkBuffers[ch].size * 2)
                }
                chunkBuffers[ch][idx] = scaled
                chunkCounts[ch] = idx + 1
                emittedFrames[ch]++
            } else {
                byteCounter[ch] = nextCount
            }
        }

        RandomAccessFile(sourceFile, "r").use { raf ->
            raf.seek(meta.audioDataOffset)
            var remaining = meta.audioDataLength
            when (meta.container) {
                DsdContainerFormat.DSF -> {
                    // DSF stores interleaved blocks: [ch0 blockSize bytes][ch1 blockSize bytes]...
                    val blkSize = meta.blockSizePerChannel.coerceAtLeast(1)
                    val chBlock = ByteArray(blkSize)
                    while (remaining > 0L && emittedFrames[0] < expectedOutFrames) {
                        for (ch in 0 until meta.channels) {
                            val toRead = min(blkSize.toLong(), remaining).toInt()
                            if (toRead <= 0) break
                            val read = raf.read(chBlock, 0, toRead)
                            if (read <= 0) {
                                remaining = 0L
                                break
                            }
                            remaining -= read.toLong()
                            for (i in 0 until read) {
                                pushDsdByte(ch, chBlock[i].toInt())
                            }
                        }
                        if ((chunkCounts.minOrNull() ?: 0) >= chunkFrames) {
                            flushReadyFrames()
                        }
                    }
                }
                DsdContainerFormat.DFF -> {
                    // DSDIFF stores byte-interleaved channels: [ch0][ch1][ch0][ch1]...
                    val buf = ByteArray(8192 - (8192 % meta.channels))
                    while (remaining > 0L && emittedFrames[0] < expectedOutFrames) {
                        val toRead = min(buf.size.toLong(), remaining).toInt()
                        val read = raf.read(buf, 0, toRead)
                        if (read <= 0) break
                        remaining -= read.toLong()
                        var ch = 0
                        for (i in 0 until read) {
                            pushDsdByte(ch, buf[i].toInt())
                            ch++
                            if (ch == meta.channels) ch = 0
                        }
                        if ((chunkCounts.minOrNull() ?: 0) >= chunkFrames) {
                            flushReadyFrames()
                        }
                    }
                }
            }
        }

        flushReadyFrames()
        return meta to targetRate
    }

    /**
     * Decodes a `.dsf` or `.dff` file into an in-memory multi-channel Float32 PCM buffer
     * (intended for short clips and unit tests; full tracks should use [decodeToCachedWav]).
     */
    fun decodeToPcm(sourceFile: File, options: DsdDecodeOptions = DsdDecodeOptions()): DecodedPcmAudio {
        val opt = options.clamped()
        val meta = inspectDsd(sourceFile) ?: error("无法解析 DSD 文件头：${sourceFile.name}")
        val targetRate = opt.targetSampleRate.hz
        val decimationRatio = (meta.sampleRate / targetRate).coerceAtLeast(1)
        val expectedFrames = (meta.sampleCountPerChannel / decimationRatio.toLong())
            .coerceIn(1L, Int.MAX_VALUE.toLong()).toInt()
        val outChannels = Array(meta.channels) { FloatArray(expectedFrames) }
        var written = 0

        decodeStreaming(sourceFile, opt) { chBufs, frames ->
            val copyLen = min(frames, expectedFrames - written)
            if (copyLen > 0) {
                for (ch in 0 until meta.channels) {
                    System.arraycopy(chBufs[ch], 0, outChannels[ch], written, copyLen)
                }
                written += copyLen
            }
        }

        val trimmed = if (written == expectedFrames) {
            outChannels
        } else {
            Array(meta.channels) { ch -> outChannels[ch].copyOf(written) }
        }
        return DecodedPcmAudio(trimmed, targetRate)
    }

    /**
     * Soft-decodes a `.dsf` / `.dff` file via constant-memory streaming and caches the decoded
     * PCM as a standard playable `.wav` file, patching RIFF/data sizes before atomic rename.
     */
    suspend fun decodeToCachedWav(
        sourceFile: File,
        cacheDir: File,
        options: DsdDecodeOptions = DsdDecodeOptions()
    ): File = withContext(Dispatchers.IO) {
        cacheDir.mkdirs()
        val opt = options.clamped()
        val key = cacheKeyFor(sourceFile, opt)
        val outFile = File(cacheDir, "$key.wav")
        if (outFile.exists() && outFile.length() > 44L) {
            return@withContext outFile
        }
        val tmpFile = File(cacheDir, "$key.tmp.wav")
        try {
            val meta = inspectDsd(sourceFile) ?: error("无法解析 DSD 文件头：${sourceFile.name}")
            val targetRate = opt.targetSampleRate.hz
            val bitsPerSample = if (opt.outputFloat32Wav) 32 else 16
            val bytesPerSample = bitsPerSample / 8
            val chCount = meta.channels.coerceIn(1, 6)
            var totalDataBytes = 0L

            BufferedOutputStream(FileOutputStream(tmpFile), 65_536).use { bos ->
                // Write 44-byte placeholder WAV header; patched via RandomAccessFile once streaming completes
                bos.write(buildWavHeader(0L, targetRate, chCount, opt.outputFloat32Wav))
                var chunkByteBuf = ByteArray(4096 * chCount * bytesPerSample)

                decodeStreaming(sourceFile, opt, chunkFrames = 4096) { chBufs, frames ->
                    val neededBytes = frames * chCount * bytesPerSample
                    if (chunkByteBuf.size < neededBytes) {
                        chunkByteBuf = ByteArray(neededBytes)
                    }
                    val bb = ByteBuffer.wrap(chunkByteBuf, 0, neededBytes).order(ByteOrder.LITTLE_ENDIAN)
                    if (opt.outputFloat32Wav) {
                        for (i in 0 until frames) {
                            for (ch in 0 until chCount) {
                                bb.putFloat(chBufs[ch][i].coerceIn(-1f, 1f))
                            }
                        }
                    } else {
                        for (i in 0 until frames) {
                            for (ch in 0 until chCount) {
                                val s = chBufs[ch][i].coerceIn(-1f, 1f)
                                bb.putShort((s * 32767f).roundToInt().coerceIn(-32768, 32767).toShort())
                            }
                        }
                    }
                    bos.write(chunkByteBuf, 0, neededBytes)
                    totalDataBytes += neededBytes.toLong()
                }
                bos.flush()
            }

            // Patch RIFF & data chunk sizes in header
            RandomAccessFile(tmpFile, "rw").use { raf ->
                raf.seek(0L)
                raf.write(buildWavHeader(totalDataBytes, targetRate, chCount, opt.outputFloat32Wav))
            }

            if (outFile.exists()) outFile.delete()
            if (!tmpFile.renameTo(outFile)) {
                tmpFile.copyTo(outFile, overwrite = true)
                tmpFile.delete()
            }
            outFile
        } catch (t: Throwable) {
            tmpFile.delete()
            throw t
        }
    }

    private fun buildWavHeader(
        dataSizeBytes: Long,
        sampleRate: Int,
        channels: Int,
        float32: Boolean
    ): ByteArray {
        val bitsPerSample = if (float32) 32 else 16
        val bytesPerSample = bitsPerSample / 8
        val formatCode: Short = if (float32) 3 else 1
        val clampedDataSize = dataSizeBytes.coerceAtMost(0xFFFF_FFD0L).toInt()
        val riffSize = (36L + (clampedDataSize.toLong() and 0xFFFF_FFFFL)).toInt()
        return ByteBuffer.allocate(44).order(ByteOrder.LITTLE_ENDIAN).apply {
            put("RIFF".toByteArray(Charsets.US_ASCII))
            putInt(riffSize)
            put("WAVE".toByteArray(Charsets.US_ASCII))
            put("fmt ".toByteArray(Charsets.US_ASCII))
            putInt(16)
            putShort(formatCode)
            putShort(channels.toShort())
            putInt(sampleRate)
            putInt(sampleRate * channels * bytesPerSample)
            putShort((channels * bytesPerSample).toShort())
            putShort(bitsPerSample.toShort())
            put("data".toByteArray(Charsets.US_ASCII))
            putInt(clampedDataSize)
        }.array()
    }

    fun writeWavFile(
        outputFile: File,
        channels: Array<FloatArray>,
        sampleRate: Int,
        float32: Boolean = false
    ) {
        outputFile.parentFile?.mkdirs()
        val chCount = channels.size.coerceAtLeast(1)
        val frames = channels.minOfOrNull { it.size } ?: 0
        val bitsPerSample = if (float32) 32 else 16
        val bytesPerSample = bitsPerSample / 8
        val dataSize = frames.toLong() * chCount.toLong() * bytesPerSample.toLong()
        val header = buildWavHeader(dataSize, sampleRate, chCount, float32)

        BufferedOutputStream(FileOutputStream(outputFile), 16_384).use { bos ->
            bos.write(header)
            val frameBuf = ByteBuffer.allocate(chCount * bytesPerSample).order(ByteOrder.LITTLE_ENDIAN)
            for (i in 0 until frames) {
                frameBuf.clear()
                for (ch in 0 until chCount) {
                    val s = channels[ch][i].coerceIn(-1f, 1f)
                    if (float32) {
                        frameBuf.putFloat(s)
                    } else {
                        frameBuf.putShort((s * 32767f).roundToInt().coerceIn(-32768, 32767).toShort())
                    }
                }
                bos.write(frameBuf.array())
            }
        }
    }

    private fun applyGainAndLimit(raw: Float, linearGain: Float, softLimit: Boolean): Float {
        val scaled = raw * linearGain
        if (!scaled.isFinite()) return 0f
        if (!softLimit) return scaled.coerceIn(-1f, 1f)
        val threshold = 0.98f
        val ax = abs(scaled)
        if (ax <= threshold) return scaled
        val headroom = 1f - threshold
        val limited = threshold + headroom * tanh(((ax - threshold) / headroom).toDouble()).toFloat()
        return if (scaled >= 0f) limited else -limited
    }

    private fun cacheKeyFor(file: File, opt: DsdDecodeOptions): String {
        val raw = "${file.absolutePath}|${file.length()}|${file.lastModified()}|${opt.targetSampleRate.hz}|${opt.gainBoostDb}|${opt.outputFloat32Wav}"
        val digest = MessageDigest.getInstance("SHA-256").digest(raw.toByteArray())
        return digest.take(12).joinToString("") { "%02x".format(it) }
    }

    // ---- Sony DSF Parser ----
    private fun parseDsf(raf: RandomAccessFile, fileSize: Long): DsdMetadata {
        raf.seek(0)
        val dsdChunk = ByteArray(28)
        raf.readFully(dsdChunk)
        val bb = ByteBuffer.wrap(dsdChunk).order(ByteOrder.LITTLE_ENDIAN)
        val dsdChunkSize = bb.getLong(4)
        require(dsdChunkSize >= 28L) { "Invalid DSF DSD chunk size" }
        val metadataOffset = bb.getLong(20)

        raf.seek(dsdChunkSize)
        val fmtChunk = ByteArray(52)
        raf.readFully(fmtChunk)
        require(String(fmtChunk, 0, 4, Charsets.US_ASCII) == "fmt ") { "Missing DSF fmt chunk" }
        val fmtBb = ByteBuffer.wrap(fmtChunk).order(ByteOrder.LITTLE_ENDIAN)
        val fmtChunkSize = fmtBb.getLong(4)
        val channels = fmtBb.getInt(24)
        val sampleRate = fmtBb.getInt(28)
        val bitsPerSample = fmtBb.getInt(32)
        val sampleCount = fmtBb.getLong(36)
        val blockSizePerChannel = fmtBb.getInt(44)
        require(channels in 1..6 && sampleRate > 0 && blockSizePerChannel > 0) { "Invalid DSF fmt parameters" }

        val dataChunkOffset = dsdChunkSize + fmtChunkSize
        raf.seek(dataChunkOffset)
        val dataHdr = ByteArray(12)
        raf.readFully(dataHdr)
        require(String(dataHdr, 0, 4, Charsets.US_ASCII) == "data") { "Missing DSF data chunk" }
        val dataChunkSize = ByteBuffer.wrap(dataHdr, 4, 8).order(ByteOrder.LITTLE_ENDIAN).long
        val audioOffset = dataChunkOffset + 12L
        val declaredPayload = (dataChunkSize - 12L).coerceAtLeast(0L)
        val maxAvailable = if (metadataOffset in (audioOffset + 1)..fileSize) metadataOffset - audioOffset else fileSize - audioOffset
        val audioLen = if (declaredPayload > 0L) min(declaredPayload, maxAvailable) else maxAvailable

        var title: String? = null
        var artist: String? = null
        var album: String? = null
        if (metadataOffset in 1 until fileSize) {
            val tagLen = min(fileSize - metadataOffset, 1024L * 1024L).toInt()
            if (tagLen >= 10) {
                raf.seek(metadataOffset)
                val tagBytes = ByteArray(tagLen)
                raf.readFully(tagBytes)
                val tags = parseSimpleId3v2(tagBytes)
                title = tags["TIT2"]
                artist = tags["TPE1"]
                album = tags["TALB"]
            }
        }

        return DsdMetadata(
            container = DsdContainerFormat.DSF,
            rateTier = DsdRateTier.fromSampleRate(sampleRate),
            sampleRate = sampleRate,
            channels = channels,
            bitsPerSample = bitsPerSample,
            lsbFirst = bitsPerSample == 1,
            sampleCountPerChannel = sampleCount,
            blockSizePerChannel = blockSizePerChannel,
            audioDataOffset = audioOffset,
            audioDataLength = audioLen,
            compressionType = "DSD ",
            durationSec = sampleCount.toDouble() / sampleRate.toDouble(),
            title = title,
            artist = artist,
            album = album
        )
    }

    // ---- Philips DSDIFF (.dff) Parser ----
    private fun parseDff(raf: RandomAccessFile, fileSize: Long): DsdMetadata {
        raf.seek(0)
        val frm = ByteArray(16)
        raf.readFully(frm)
        require(String(frm, 0, 4, Charsets.US_ASCII) == "FRM8" && String(frm, 12, 4, Charsets.US_ASCII) == "DSD ") {
            "Invalid DSDIFF FRM8/DSD header"
        }

        var sampleRate = 0
        var channels = 0
        var compression = "DSD "
        var audioOffset = 0L
        var audioLength = 0L
        var title: String? = null
        var artist: String? = null
        var album: String? = null

        var offset = 16L
        val chunkHdr = ByteArray(12)
        while (offset + 12L <= fileSize) {
            raf.seek(offset)
            raf.readFully(chunkHdr)
            val id = String(chunkHdr, 0, 4, Charsets.US_ASCII)
            val size = ByteBuffer.wrap(chunkHdr, 4, 8).order(ByteOrder.BIG_ENDIAN).long
            val payloadStart = offset + 12L
            val nextOffset = payloadStart + size + (size and 1L)

            when (id) {
                "PROP" -> {
                    val propLen = min(size, 65_536L).toInt()
                    val propBytes = ByteArray(propLen)
                    raf.readFully(propBytes)
                    if (propLen >= 4 && String(propBytes, 0, 4, Charsets.US_ASCII) == "SND ") {
                        var p = 4
                        while (p + 12 <= propLen) {
                            val subId = String(propBytes, p, 4, Charsets.US_ASCII)
                            val subSize = ByteBuffer.wrap(propBytes, p + 4, 8).order(ByteOrder.BIG_ENDIAN).long.toInt()
                            val subStart = p + 12
                            if (subSize < 0 || subStart + subSize > propLen) break
                            when (subId) {
                                "FS  " -> if (subSize >= 4) sampleRate = ByteBuffer.wrap(propBytes, subStart, 4).order(ByteOrder.BIG_ENDIAN).int
                                "CHNL" -> if (subSize >= 2) channels = ByteBuffer.wrap(propBytes, subStart, 2).order(ByteOrder.BIG_ENDIAN).short.toInt() and 0xFFFF
                                "CMPR" -> if (subSize >= 4) compression = String(propBytes, subStart, 4, Charsets.US_ASCII)
                            }
                            p = subStart + subSize + (subSize and 1)
                        }
                    }
                }
                "DSD " -> {
                    audioOffset = payloadStart
                    audioLength = min(size, (fileSize - payloadStart).coerceAtLeast(0L))
                }
                "DST " -> {
                    compression = "DST "
                    audioOffset = payloadStart
                    audioLength = min(size, (fileSize - payloadStart).coerceAtLeast(0L))
                }
                "DIIN" -> {
                    val len = min(size, 65_536L).toInt()
                    val diin = ByteArray(len)
                    raf.readFully(diin)
                    var p = 0
                    while (p + 12 <= len) {
                        val subId = String(diin, p, 4, Charsets.US_ASCII)
                        val subSize = ByteBuffer.wrap(diin, p + 4, 8).order(ByteOrder.BIG_ENDIAN).long.toInt()
                        val subStart = p + 12
                        if (subSize >= 4 && subStart + subSize <= len) {
                            val strLen = ByteBuffer.wrap(diin, subStart, 4).order(ByteOrder.BIG_ENDIAN).int
                            if (strLen > 0 && subStart + 4 + strLen <= subStart + subSize) {
                                val text = String(diin, subStart + 4, strLen, Charsets.UTF_8).trim()
                                if (subId == "DITI") title = text
                                if (subId == "DIAR") artist = text
                            }
                        }
                        p = subStart + subSize + (subSize and 1)
                    }
                }
                "ID3 " -> {
                    val id3Len = min(size, 1024L * 1024L).toInt()
                    if (id3Len >= 10) {
                        val id3Bytes = ByteArray(id3Len)
                        raf.readFully(id3Bytes)
                        val tags = parseSimpleId3v2(id3Bytes)
                        title = title ?: tags["TIT2"]
                        artist = artist ?: tags["TPE1"]
                        album = album ?: tags["TALB"]
                    }
                }
            }

            if (nextOffset <= offset || nextOffset > fileSize) break
            offset = nextOffset
        }

        require(sampleRate > 0 && channels in 1..6) { "Missing valid FS/CHNL in DSDIFF PROP chunk" }
        val sampleCountPerChannel = (audioLength / channels.toLong()) * 8L
        return DsdMetadata(
            container = DsdContainerFormat.DFF,
            rateTier = DsdRateTier.fromSampleRate(sampleRate),
            sampleRate = sampleRate,
            channels = channels,
            bitsPerSample = 8,
            lsbFirst = false,
            sampleCountPerChannel = sampleCountPerChannel,
            blockSizePerChannel = 1,
            audioDataOffset = audioOffset,
            audioDataLength = audioLength,
            compressionType = compression,
            durationSec = sampleCountPerChannel.toDouble() / sampleRate.toDouble(),
            title = title,
            artist = artist,
            album = album
        )
    }

    private fun parseSimpleId3v2(bytes: ByteArray): Map<String, String> {
        if (bytes.size < 10 || String(bytes, 0, 3, Charsets.US_ASCII) != "ID3") return emptyMap()
        val major = bytes[3].toInt() and 0xFF
        val tagSize = ((bytes[6].toInt() and 0x7F) shl 21) or
            ((bytes[7].toInt() and 0x7F) shl 14) or
            ((bytes[8].toInt() and 0x7F) shl 7) or
            (bytes[9].toInt() and 0x7F)
        val limit = min(bytes.size, 10 + tagSize)
        val out = mutableMapOf<String, String>()
        var pos = 10
        while (pos + 10 <= limit) {
            val id = String(bytes, pos, 4, Charsets.US_ASCII)
            if (id.all { it == '\u0000' }) break
            val frameSize = if (major == 4) {
                ((bytes[pos + 4].toInt() and 0x7F) shl 21) or
                    ((bytes[pos + 5].toInt() and 0x7F) shl 14) or
                    ((bytes[pos + 6].toInt() and 0x7F) shl 7) or
                    (bytes[pos + 7].toInt() and 0x7F)
            } else {
                ByteBuffer.wrap(bytes, pos + 4, 4).order(ByteOrder.BIG_ENDIAN).int
            }
            val start = pos + 10
            if (frameSize <= 1 || start + frameSize > limit) break
            if (id.startsWith("T")) {
                val enc = bytes[start].toInt() and 0xFF
                val charset = when (enc) {
                    1 -> Charsets.UTF_16
                    2 -> Charsets.UTF_16BE
                    3 -> Charsets.UTF_8
                    else -> Charsets.ISO_8859_1
                }
                val value = String(bytes, start + 1, frameSize - 1, charset).trim('\u0000', ' ')
                if (value.isNotEmpty()) out[id] = value
            }
            pos = start + frameSize
        }
        return out
    }
}

// ==================== APE / WavPack / Ogg-Vorbis Header & Duration Inspector ====================

@Serializable
enum class AudioDecodingTier(val badge: String) {
    HARDWARE_NATIVE("原生硬解"),
    ON_DEVICE_SOFT_DECODED("端侧原生软解"),
    METADATA_AND_TRANSCODE("元信息索引·服务端转码")
}

@Serializable
data class HiResAudioInspection(
    val formatName: String,
    val containerExtension: String,
    val sampleRateHz: Int,
    val channels: Int,
    val bitsPerSample: Int? = null,
    val durationSec: Double? = null,
    val bitrateKbps: Int? = null,
    val decodingTier: AudioDecodingTier,
    val title: String? = null,
    val artist: String? = null,
    val album: String? = null,
    val extraSummary: String = ""
)

data class FormatCapabilityEntry(
    val name: String,
    val extensions: List<String>,
    val tier: AudioDecodingTier,
    val specSummary: String
)

object HiResFormatInspector {
    private val WAVPACK_SAMPLE_RATES = intArrayOf(
        6000, 8000, 9600, 11025, 12000, 16000, 22050, 24000,
        32000, 44100, 48000, 64000, 88200, 96000, 192000, 0
    )

    val formatCatalog: List<FormatCapabilityEntry> = listOf(
        FormatCapabilityEntry("FLAC / WAV / ALAC", listOf("flac", "wav", "m4a"), AudioDecodingTier.HARDWARE_NATIVE, "最高 384 kHz / 24-32 bit 硬件直出"),
        FormatCapabilityEntry("DSD (Sony DSF / Philips DFF)", listOf("dsf", "dff"), AudioDecodingTier.ON_DEVICE_SOFT_DECODED, "DSD64/128/256 64 阶 Blackman-Harris FIR 本地软解"),
        FormatCapabilityEntry("Ogg Vorbis / Opus", listOf("ogg", "opus"), AudioDecodingTier.HARDWARE_NATIVE, "Media3 原生播放 + 本地 VorbisComment / 时长解析"),
        FormatCapabilityEntry("Monkey's Audio (APE)", listOf("ape"), AudioDecodingTier.METADATA_AND_TRANSCODE, "端侧解析 MAC 头/压缩级别/精确时长与 APEv2 标签"),
        FormatCapabilityEntry("WavPack (.wv)", listOf("wv"), AudioDecodingTier.METADATA_AND_TRANSCODE, "端侧解析 wvpk 块头/采样率/位深与精确时长")
    )

    fun inspectFile(file: File): HiResAudioInspection? {
        if (!file.exists() || !file.isFile || file.length() < 16L) return null
        val head = RandomAccessFile(file, "r").use { raf ->
            val n = min(file.length(), 65_536L).toInt()
            ByteArray(n).also { raf.readFully(it) }
        }
        val magic4 = String(head, 0, 4, Charsets.US_ASCII)
        return when (magic4) {
            "DSD ", "FRM8" -> {
                val dsd = NativeDsdSoftDecoder.inspectDsd(file) ?: return null
                HiResAudioInspection(
                    formatName = dsd.formatDisplayName,
                    containerExtension = file.extension.lowercase().ifEmpty { dsd.container.label.lowercase() },
                    sampleRateHz = dsd.sampleRate,
                    channels = dsd.channels,
                    bitsPerSample = 1,
                    durationSec = dsd.durationSec,
                    bitrateKbps = ((dsd.sampleRate.toLong() * dsd.channels) / 1000L).toInt(),
                    decodingTier = AudioDecodingTier.ON_DEVICE_SOFT_DECODED,
                    title = dsd.title,
                    artist = dsd.artist,
                    album = dsd.album,
                    extraSummary = "${dsd.rateTier.label} 1-bit PDM · 64-tap FIR LUT 端侧软解"
                )
            }
            "MAC " -> parseApe(head, file.length())
            "wvpk" -> parseWavPack(head, file.length())
            "OggS" -> {
                val tail = RandomAccessFile(file, "r").use { raf ->
                    val tailSize = min(file.length(), 65_536L).toInt()
                    raf.seek(file.length() - tailSize)
                    ByteArray(tailSize).also { raf.readFully(it) }
                }
                parseOggVorbis(head, tail)
            }
            else -> null
        }
    }

    /**
     * Parses Monkey's Audio (`.ape`) `'MAC '` header (versions >= 3980 and legacy < 3980).
     */
    fun parseApe(bytes: ByteArray, fileSize: Long = bytes.size.toLong()): HiResAudioInspection? {
        if (bytes.size < 32 || String(bytes, 0, 4, Charsets.US_ASCII) != "MAC ") return null
        val bb = ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN)
        val version = bb.getShort(4).toInt() and 0xFFFF
        val compressionLevel: Int
        val blocksPerFrame: Long
        val finalFrameBlocks: Long
        val totalFrames: Long
        val bitsPerSample: Int
        val channels: Int
        val sampleRate: Int

        if (version >= 3980) {
            if (bytes.size < 76) return null
            val descriptorBytes = bb.getInt(8)
            val headerOffset = if (descriptorBytes in 52..bytes.size - 24) descriptorBytes else 52
            if (headerOffset + 24 > bytes.size) return null
            compressionLevel = bb.getShort(headerOffset).toInt() and 0xFFFF
            blocksPerFrame = bb.getInt(headerOffset + 4).toLong() and 0xFFFFFFFFL
            finalFrameBlocks = bb.getInt(headerOffset + 8).toLong() and 0xFFFFFFFFL
            totalFrames = bb.getInt(headerOffset + 12).toLong() and 0xFFFFFFFFL
            bitsPerSample = bb.getShort(headerOffset + 16).toInt() and 0xFFFF
            channels = bb.getShort(headerOffset + 18).toInt() and 0xFFFF
            sampleRate = bb.getInt(headerOffset + 20)
        } else {
            compressionLevel = bb.getShort(6).toInt() and 0xFFFF
            channels = bb.getShort(10).toInt() and 0xFFFF
            sampleRate = bb.getInt(12)
            totalFrames = bb.getInt(24).toLong() and 0xFFFFFFFFL
            finalFrameBlocks = bb.getInt(28).toLong() and 0xFFFFFFFFL
            blocksPerFrame = if (version >= 3950) 73728L * 4L else 73728L
            bitsPerSample = 16
        }
        if (sampleRate <= 0 || channels <= 0) return null
        val totalBlocks = if (totalFrames > 0L) (totalFrames - 1L) * blocksPerFrame + finalFrameBlocks else 0L
        val durationSec = if (totalBlocks > 0L) totalBlocks.toDouble() / sampleRate.toDouble() else null
        val bitrate = durationSec?.takeIf { it > 0.1 }?.let { ((fileSize * 8.0) / (it * 1000.0)).roundToInt() }
        val compLabel = when (compressionLevel) {
            1000 -> "Fast"
            2000 -> "Normal"
            3000 -> "High"
            4000 -> "Extra High"
            5000 -> "Insane"
            else -> "L$compressionLevel"
        }
        return HiResAudioInspection(
            formatName = "Monkey's Audio (APE)",
            containerExtension = "ape",
            sampleRateHz = sampleRate,
            channels = channels,
            bitsPerSample = bitsPerSample,
            durationSec = durationSec,
            bitrateKbps = bitrate,
            decodingTier = AudioDecodingTier.METADATA_AND_TRANSCODE,
            extraSummary = "MAC v${version / 100.0} · $compLabel · $bitsPerSample-bit"
        )
    }

    /**
     * Parses WavPack (`.wv`) `'wvpk'` block header for sample rate, channels, bit depth, and exact duration.
     */
    fun parseWavPack(bytes: ByteArray, fileSize: Long = bytes.size.toLong()): HiResAudioInspection? {
        if (bytes.size < 32 || String(bytes, 0, 4, Charsets.US_ASCII) != "wvpk") return null
        val bb = ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN)
        val version = bb.getShort(8).toInt() and 0xFFFF
        val totalSamples = bb.getInt(12).toLong() and 0xFFFFFFFFL
        val flags = bb.getInt(24)

        val bytesPerSample = (flags and 0x03) + 1
        val bitsPerSample = bytesPerSample * 8
        val isMono = (flags and 0x04) != 0
        val channels = if (isMono) 1 else 2
        val isHybrid = (flags and 0x08) != 0
        val isFloat = (flags and 0x80) != 0
        val srIdx = (flags ushr 23) and 0x0F
        val sampleRate = WAVPACK_SAMPLE_RATES.getOrElse(srIdx) { 44_100 }.takeIf { it > 0 } ?: 44_100
        val durationSec = if (totalSamples > 0L && totalSamples != 0xFFFFFFFFL) {
            totalSamples.toDouble() / sampleRate.toDouble()
        } else null
        val bitrate = durationSec?.takeIf { it > 0.1 }?.let { ((fileSize * 8.0) / (it * 1000.0)).roundToInt() }

        return HiResAudioInspection(
            formatName = "WavPack",
            containerExtension = "wv",
            sampleRateHz = sampleRate,
            channels = channels,
            bitsPerSample = bitsPerSample,
            durationSec = durationSec,
            bitrateKbps = bitrate,
            decodingTier = AudioDecodingTier.METADATA_AND_TRANSCODE,
            extraSummary = "v0x${version.toString(16)} · ${if (isHybrid) "Hybrid" else "Lossless"}${if (isFloat) " Float32" else " $bitsPerSample-bit"}"
        )
    }

    /**
     * Parses Ogg Vorbis (`.ogg`) identification header, VorbisComment tags, and last OggS granule position for duration.
     */
    fun parseOggVorbis(headBytes: ByteArray, tailBytes: ByteArray = headBytes): HiResAudioInspection? {
        if (headBytes.size < 58 || String(headBytes, 0, 4, Charsets.US_ASCII) != "OggS") return null
        val packets = extractOggPackets(headBytes, maxPackets = 2)
        if (packets.isEmpty()) return null
        val idPacket = packets[0]
        if (idPacket.size < 30 || idPacket[0] != 1.toByte() ||
            String(idPacket, 1, 6, Charsets.US_ASCII) != "vorbis"
        ) return null

        val bb = ByteBuffer.wrap(idPacket).order(ByteOrder.LITTLE_ENDIAN)
        val version = bb.getInt(7)
        if (version != 0) return null
        val channels = idPacket[11].toInt() and 0xFF
        val sampleRate = bb.getInt(12)
        if (channels <= 0 || sampleRate <= 0) return null
        val nominalBitrate = bb.getInt(20).takeIf { it > 0 }

        val comments = if (packets.size >= 2) parseVorbisComments(packets[1]) else emptyMap()
        val lastGranule = maxOf(
            findLastOggGranule(headBytes) ?: 0L,
            findLastOggGranule(tailBytes) ?: 0L
        )
        val durationSec = if (lastGranule > 0L) lastGranule.toDouble() / sampleRate.toDouble() else null

        return HiResAudioInspection(
            formatName = "Ogg Vorbis",
            containerExtension = "ogg",
            sampleRateHz = sampleRate,
            channels = channels,
            bitsPerSample = null,
            durationSec = durationSec,
            bitrateKbps = nominalBitrate?.div(1000),
            decodingTier = AudioDecodingTier.HARDWARE_NATIVE,
            title = comments["TITLE"],
            artist = comments["ARTIST"] ?: comments["ALBUMARTIST"],
            album = comments["ALBUM"],
            extraSummary = "Ogg Vorbis · ${nominalBitrate?.div(1000) ?: 0} kbps"
        )
    }

    private fun extractOggPackets(data: ByteArray, maxPackets: Int): List<ByteArray> {
        val packets = mutableListOf<ByteArray>()
        var current = java.io.ByteArrayOutputStream()
        var pos = 0
        while (pos + 27 <= data.size && packets.size < maxPackets) {
            if (String(data, pos, 4, Charsets.US_ASCII) != "OggS") break
            val segCount = data[pos + 26].toInt() and 0xFF
            val segTableStart = pos + 27
            var dataPos = segTableStart + segCount
            if (dataPos > data.size) break
            for (s in 0 until segCount) {
                val segLen = data[segTableStart + s].toInt() and 0xFF
                if (dataPos + segLen > data.size) return packets
                current.write(data, dataPos, segLen)
                dataPos += segLen
                if (segLen < 255) {
                    packets.add(current.toByteArray())
                    current = java.io.ByteArrayOutputStream()
                    if (packets.size >= maxPackets) break
                }
            }
            pos = dataPos
        }
        return packets
    }

    private fun parseVorbisComments(packet: ByteArray): Map<String, String> {
        if (packet.size < 15 || packet[0] != 3.toByte() || String(packet, 1, 6, Charsets.US_ASCII) != "vorbis") {
            return emptyMap()
        }
        val bb = ByteBuffer.wrap(packet).order(ByteOrder.LITTLE_ENDIAN)
        var cursor = 7
        val vendorLen = bb.getInt(cursor)
        cursor += 4 + vendorLen
        if (cursor + 4 > packet.size) return emptyMap()
        val count = bb.getInt(cursor).coerceAtMost(256)
        cursor += 4
        val result = mutableMapOf<String, String>()
        for (i in 0 until count) {
            if (cursor + 4 > packet.size) break
            val len = bb.getInt(cursor)
            cursor += 4
            if (len < 0 || cursor + len > packet.size) break
            val entry = String(packet, cursor, len, Charsets.UTF_8)
            val eq = entry.indexOf('=')
            if (eq > 0) {
                val k = entry.substring(0, eq).uppercase()
                val v = entry.substring(eq + 1).trim()
                if (v.isNotEmpty() && !result.containsKey(k)) result[k] = v
            }
            cursor += len
        }
        return result
    }

    private fun findLastOggGranule(data: ByteArray): Long? {
        var best: Long? = null
        var i = 0
        while (i + 27 <= data.size) {
            if (data[i] == 'O'.code.toByte() && data[i + 1] == 'g'.code.toByte() &&
                data[i + 2] == 'g'.code.toByte() && data[i + 3] == 'S'.code.toByte() &&
                data[i + 4] == 0.toByte()
            ) {
                val granule = ByteBuffer.wrap(data, i + 6, 8).order(ByteOrder.LITTLE_ENDIAN).long
                if (granule > 0L && granule != -1L) {
                    best = maxOf(best ?: 0L, granule)
                }
                i += 27
            } else {
                i++
            }
        }
        return best
    }
}
