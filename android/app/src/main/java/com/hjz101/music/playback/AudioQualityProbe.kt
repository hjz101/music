package com.hjz101.music.playback

import com.hjz101.music.model.AudioQuality
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import okhttp3.OkHttpClient
import okhttp3.Request
import java.util.concurrent.TimeUnit

/**
 * Lightweight 42-byte Range probe that inspects actual audio stream headers
 * (FLAC STREAMINFO sample rate & bit depth, or MP3/AAC magic bytes) so the UI
 * displays verified real audio quality instead of blindly trusting plugin labels.
 */
object AudioQualityProbe {
    data class ProbeResult(
        val detectedQuality: AudioQuality,
        val sampleRateHz: Int? = null,
        val bitDepth: Int? = null
    )

    private val probeClient = OkHttpClient.Builder()
        .connectTimeout(4, TimeUnit.SECONDS)
        .readTimeout(4, TimeUnit.SECONDS)
        .followRedirects(true)
        .build()

    /**
     * Parses the first 42 bytes of an audio stream (FLAC STREAMINFO or MP3/AAC header).
     */
    fun inspectHeader(header: ByteArray, contentType: String? = null, claimedQuality: AudioQuality? = null): ProbeResult? {
        if (header.size >= 42 &&
            header[0] == 'f'.code.toByte() &&
            header[1] == 'L'.code.toByte() &&
            header[2] == 'a'.code.toByte() &&
            header[3] == 'C'.code.toByte() &&
            (header[4].toInt() and 0x7F) == 0 &&
            header[5].toInt() == 0 &&
            header[6].toInt() == 0 &&
            header[7].toInt() == 34
        ) {
            var info = 0L
            for (i in 18 until 26) {
                info = (info shl 8) or (header[i].toLong() and 0xFFL)
            }
            val sampleRate = (info ushr 44).toInt()
            val bitDepth = (((info ushr 36) and 0x1FL) + 1L).toInt()
            if (sampleRate > 0) {
                val quality = if (sampleRate > 48_000 || bitDepth > 16) {
                    AudioQuality.FLAC24
                } else {
                    AudioQuality.FLAC
                }
                return ProbeResult(quality, sampleRate, bitDepth)
            }
        }

        // RIFF WAVE / PCM
        if (header.size >= 12 &&
            header[0] == 'R'.code.toByte() &&
            header[1] == 'I'.code.toByte() &&
            header[2] == 'F'.code.toByte() &&
            header[3] == 'F'.code.toByte() &&
            header[8] == 'W'.code.toByte() &&
            header[9] == 'A'.code.toByte() &&
            header[10] == 'V'.code.toByte() &&
            header[11] == 'E'.code.toByte()
        ) {
            return ProbeResult(AudioQuality.FLAC)
        }

        val mime = contentType?.lowercase().orEmpty()
        val isId3Mp3 = header.size >= 3 &&
            header[0] == 'I'.code.toByte() &&
            header[1] == 'D'.code.toByte() &&
            header[2] == '3'.code.toByte()
        val isRawMp3 = header.size >= 2 &&
            (header[0].toInt() and 0xFF) == 0xFF &&
            (header[1].toInt() and 0xE0) == 0xE0 &&
            (header[1].toInt() and 0x06) != 0x00 // layer != 00 (ADTS uses layer 00)
        val isAdtsAac = header.size >= 2 &&
            (header[0].toInt() and 0xFF) == 0xFF &&
            (header[1].toInt() and 0xF6) == 0xF0

        if (isId3Mp3 || isRawMp3 || isAdtsAac || mime.contains("mpeg") || mime.contains("aac")) {
            // If plugin falsely claimed FLAC/Hi-Res for an MP3/AAC stream, cap at Q320K
            val honestLossy = when (claimedQuality) {
                AudioQuality.Q128K -> AudioQuality.Q128K
                else -> AudioQuality.Q320K
            }
            return ProbeResult(honestLossy)
        }

        return null
    }

    suspend fun probeRemoteUrl(
        url: String,
        headers: Map<String, String>,
        claimedQuality: AudioQuality
    ): ProbeResult? = withContext(Dispatchers.IO) {
        if (!url.startsWith("http://") && !url.startsWith("https://")) return@withContext null
        runCatching {
            val reqBuilder = Request.Builder()
                .url(url)
                .header("Range", "bytes=0-41")
            headers.forEach { (k, v) ->
                if (!k.equals("Range", ignoreCase = true)) {
                    reqBuilder.header(k, v)
                }
            }
            probeClient.newCall(reqBuilder.build()).execute().use { resp ->
                if (resp.code !in 200..299) return@use null
                val stream = resp.body?.byteStream() ?: return@use null
                val buf = ByteArray(42)
                var read = 0
                while (read < buf.size) {
                    val n = stream.read(buf, read, buf.size - read)
                    if (n <= 0) break
                    read += n
                }
                if (read < 4) return@use null
                inspectHeader(buf.copyOf(read), resp.header("Content-Type"), claimedQuality)
            }
        }.getOrNull()
    }
}
