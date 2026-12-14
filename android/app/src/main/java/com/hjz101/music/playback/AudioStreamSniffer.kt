package com.hjz101.music.playback

enum class AudioStreamKind {
    PROGRESSIVE,
    HLS,
    INVALID
}

/**
 * Strict magic-byte sniffer for ExoPlayer-supported audio containers and HLS playlists.
 * Rejects HTML/JSON/XML error pages, encrypted VIP blobs (.ncm/.qmc/.kgm), images, and
 * arbitrary binary garbage before they reach ExoPlayer or the disk stream cache.
 */
object AudioStreamSniffer {

    fun sniff(bytes: ByteArray): AudioStreamKind {
        if (bytes.size < 4) return AudioStreamKind.INVALID

        // 1. HLS playlist (#EXTM3U), allowing optional UTF-8 BOM and leading whitespace
        val textHead = stripBom(bytes).toString(Charsets.UTF_8).trimStart()
        if (textHead.startsWith("#EXTM3U", ignoreCase = true)) {
            return AudioStreamKind.HLS
        }

        // 2. ID3v2 tag (MP3 / AAC / FLAC-in-ID3)
        if (bytes[0] == 0x49.toByte() && bytes[1] == 0x44.toByte() && bytes[2] == 0x33.toByte()) {
            return AudioStreamKind.PROGRESSIVE
        }

        // 3. FLAC ("fLaC")
        if (matchesAscii(bytes, 0, "fLaC")) {
            return AudioStreamKind.PROGRESSIVE
        }

        // 4. Ogg / Opus / Vorbis ("OggS")
        if (matchesAscii(bytes, 0, "OggS")) {
            return AudioStreamKind.PROGRESSIVE
        }

        // 5. WAV ("RIFF....WAVE")
        if (bytes.size >= 12 && matchesAscii(bytes, 0, "RIFF") && matchesAscii(bytes, 8, "WAVE")) {
            return AudioStreamKind.PROGRESSIVE
        }

        // 6. MP4 / M4A / fMP4 ("....ftyp" or "....moov" or "....styp")
        if (bytes.size >= 8 && (
                matchesAscii(bytes, 4, "ftyp") ||
                matchesAscii(bytes, 4, "moov") ||
                matchesAscii(bytes, 4, "styp")
            )
        ) {
            return AudioStreamKind.PROGRESSIVE
        }

        // 7. WebM / Matroska (EBML header 1A 45 DF A3)
        if (bytes[0] == 0x1A.toByte() && bytes[1] == 0x45.toByte() &&
            bytes[2] == 0xDF.toByte() && bytes[3] == 0xA3.toByte()
        ) {
            return AudioStreamKind.PROGRESSIVE
        }

        // 8. FLV ("FLV\x01")
        if (matchesAscii(bytes, 0, "FLV") && (bytes[3].toInt() and 0xFF) == 1) {
            return AudioStreamKind.PROGRESSIVE
        }

        // 9. AMR ("#!AMR")
        if (bytes.size >= 5 && matchesAscii(bytes, 0, "#!AMR")) {
            return AudioStreamKind.PROGRESSIVE
        }

        // 10. AC-3 sync word (0B 77)
        if (bytes[0] == 0x0B.toByte() && bytes[1] == 0x77.toByte()) {
            return AudioStreamKind.PROGRESSIVE
        }

        // 11. Raw ADTS AAC or MPEG Audio (MP3/MP2) frame sync within leading padding bytes
        val scanLimit = (bytes.size - 4).coerceAtMost(64)
        for (i in 0..scanLimit) {
            if (isAdtsHeader(bytes, i) || isMpegAudioHeader(bytes, i)) {
                return AudioStreamKind.PROGRESSIVE
            }
        }

        return AudioStreamKind.INVALID
    }

    private fun isAdtsHeader(b: ByteArray, offset: Int): Boolean {
        val b0 = b[offset].toInt() and 0xFF
        val b1 = b[offset + 1].toInt() and 0xFF
        val b2 = b[offset + 2].toInt() and 0xFF
        if (b0 != 0xFF || (b1 and 0xF6) != 0xF0) return false
        val sampleRateIndex = (b2 ushr 2) and 0x0F
        return sampleRateIndex < 13
    }

    private fun isMpegAudioHeader(b: ByteArray, offset: Int): Boolean {
        val b0 = b[offset].toInt() and 0xFF
        val b1 = b[offset + 1].toInt() and 0xFF
        val b2 = b[offset + 2].toInt() and 0xFF
        if (b0 != 0xFF || (b1 and 0xE0) != 0xE0) return false
        val version = (b1 ushr 3) and 0x03
        val layer = (b1 ushr 1) and 0x03
        val bitrateIdx = (b2 ushr 4) and 0x0F
        val sampleRateIdx = (b2 ushr 2) and 0x03
        // Reject reserved MPEG version (01), reserved layer (00), bad bitrate (0000/1111), reserved sample rate (11)
        return version != 0x01 && layer != 0x00 && bitrateIdx != 0x00 && bitrateIdx != 0x0F && sampleRateIdx != 0x03
    }

    private fun matchesAscii(bytes: ByteArray, offset: Int, ascii: String): Boolean {
        if (offset + ascii.length > bytes.size) return false
        for (i in ascii.indices) {
            if (bytes[offset + i].toInt().toChar() != ascii[i]) return false
        }
        return true
    }

    private fun stripBom(bytes: ByteArray): ByteArray {
        return if (bytes.size >= 3 &&
            bytes[0] == 0xEF.toByte() &&
            bytes[1] == 0xBB.toByte() &&
            bytes[2] == 0xBF.toByte()
        ) {
            bytes.copyOfRange(3, bytes.size)
        } else {
            bytes
        }
    }
}
