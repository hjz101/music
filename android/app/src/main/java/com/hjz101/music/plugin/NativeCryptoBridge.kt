package com.hjz101.music.plugin

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonObject
import java.security.MessageDigest
import java.util.Base64
import javax.crypto.Cipher
import javax.crypto.Mac
import javax.crypto.spec.IvParameterSpec
import javax.crypto.spec.SecretKeySpec

object NativeCryptoBridge {
    private val json = Json { ignoreUnknownKeys = true }

    fun handle(op: String, payloadJson: String): String {
        val obj = runCatching { json.parseToJsonElement(payloadJson).jsonObject }.getOrNull()
            ?: throw IllegalArgumentException("Invalid crypto payload JSON")
        fun str(key: String): String = (obj[key] as? JsonPrimitive)?.contentOrNull ?: ""

        return when (op.lowercase()) {
            "md5" -> digestHex("MD5", str("text").toByteArray(Charsets.UTF_8))
            "sha1" -> digestHex("SHA-1", str("text").toByteArray(Charsets.UTF_8))
            "sha256" -> digestHex("SHA-256", str("text").toByteArray(Charsets.UTF_8))
            "hmac_sha256" -> {
                val rawKey = str("key").toByteArray(Charsets.UTF_8)
                // RFC 2104: an empty HMAC key is zero-padded to the 64-byte SHA-256 block size
                val effectiveKey = if (rawKey.isEmpty()) ByteArray(64) else rawKey
                val mac = Mac.getInstance("HmacSHA256")
                mac.init(SecretKeySpec(effectiveKey, "HmacSHA256"))
                mac.doFinal(str("text").toByteArray(Charsets.UTF_8)).toHex()
            }
            "aes_encrypt" -> {
                val keyBytes = normalizeAesKey(decodeKeyOrIv(str("key"), str("keyEnc")))
                val mode = str("mode").lowercase().ifEmpty { "cbc" }
                val cipher = Cipher.getInstance(if (mode == "ecb") "AES/ECB/PKCS5Padding" else "AES/CBC/PKCS5Padding")
                val keySpec = SecretKeySpec(keyBytes, "AES")
                if (mode == "ecb") {
                    cipher.init(Cipher.ENCRYPT_MODE, keySpec)
                } else {
                    val ivBytes = decodeKeyOrIv(str("iv"), str("ivEnc")).copyOf(16)
                    cipher.init(Cipher.ENCRYPT_MODE, keySpec, IvParameterSpec(ivBytes))
                }
                cipher.doFinal(str("text").toByteArray(Charsets.UTF_8)).toHex()
            }
            "aes_decrypt" -> {
                val keyBytes = normalizeAesKey(decodeKeyOrIv(str("key"), str("keyEnc")))
                val mode = str("mode").lowercase().ifEmpty { "cbc" }
                val cipher = Cipher.getInstance(if (mode == "ecb") "AES/ECB/PKCS5Padding" else "AES/CBC/PKCS5Padding")
                val keySpec = SecretKeySpec(keyBytes, "AES")
                if (mode == "ecb") {
                    cipher.init(Cipher.DECRYPT_MODE, keySpec)
                } else {
                    val ivBytes = decodeKeyOrIv(str("iv"), str("ivEnc")).copyOf(16)
                    cipher.init(Cipher.DECRYPT_MODE, keySpec, IvParameterSpec(ivBytes))
                }
                val rawCipher = decodeBase64Flexible(str("cipherBase64"))
                cipher.doFinal(rawCipher).toHex()
            }
            else -> throw IllegalArgumentException("Unsupported crypto op: $op")
        }
    }

    internal fun normalizeAesKey(raw: ByteArray): ByteArray = when {
        raw.size == 16 || raw.size == 24 || raw.size == 32 -> raw
        raw.size < 16 -> raw.copyOf(16)
        raw.size < 32 -> raw.copyOf(16)
        else -> raw.copyOf(32)
    }

    private fun decodeKeyOrIv(raw: String, enc: String): ByteArray = when (enc.lowercase()) {
        "hex" -> hexToBytes(raw)
        "base64" -> decodeBase64Flexible(raw)
        else -> raw.toByteArray(Charsets.UTF_8)
    }

    private fun decodeBase64Flexible(raw: String): ByteArray {
        val cleaned = raw
            .replace('-', '+')
            .replace('_', '/')
            .replace(Regex("\\s+"), "")
        if (cleaned.isEmpty()) return ByteArray(0)
        val padded = when (cleaned.length % 4) {
            2 -> "$cleaned=="
            3 -> "$cleaned="
            else -> cleaned
        }
        return Base64.getMimeDecoder().decode(padded)
    }

    private fun digestHex(algorithm: String, data: ByteArray): String =
        MessageDigest.getInstance(algorithm).digest(data).toHex()

    private fun ByteArray.toHex(): String = joinToString("") { "%02x".format(it) }

    private fun hexToBytes(hex: String): ByteArray {
        val clean = hex.replace(Regex("\\s+"), "")
        if (clean.isEmpty()) return ByteArray(0)
        val even = if (clean.length % 2 == 1) "0$clean" else clean
        val out = ByteArray(even.length / 2)
        for (i in out.indices) {
            val byteVal = even.substring(i * 2, i * 2 + 2).toIntOrNull(16)
                ?: throw IllegalArgumentException("Invalid hex string")
            out[i] = byteVal.toByte()
        }
        return out
    }
}
