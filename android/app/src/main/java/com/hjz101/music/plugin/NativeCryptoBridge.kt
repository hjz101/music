package com.hjz101.music.plugin

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import java.security.MessageDigest
import java.util.Base64
import javax.crypto.Cipher
import javax.crypto.Mac
import javax.crypto.spec.IvParameterSpec
import javax.crypto.spec.SecretKeySpec

object NativeCryptoBridge {
    private val json = Json { ignoreUnknownKeys = true }

    fun handle(op: String, payloadJson: String): String {
        val obj = json.parseToJsonElement(payloadJson).jsonObject
        fun str(key: String): String = obj[key]?.jsonPrimitive?.content ?: ""

        return when (op.lowercase()) {
            "md5" -> digestHex("MD5", str("text").toByteArray(Charsets.UTF_8))
            "sha1" -> digestHex("SHA-1", str("text").toByteArray(Charsets.UTF_8))
            "sha256" -> digestHex("SHA-256", str("text").toByteArray(Charsets.UTF_8))
            "hmac_sha256" -> {
                val mac = Mac.getInstance("HmacSHA256")
                mac.init(SecretKeySpec(str("key").toByteArray(Charsets.UTF_8), "HmacSHA256"))
                mac.doFinal(str("text").toByteArray(Charsets.UTF_8)).toHex()
            }
            "aes_encrypt" -> {
                val keyBytes = decodeKeyOrIv(str("key"), str("keyEnc"))
                val mode = str("mode").lowercase().ifEmpty { "cbc" }
                val cipher = Cipher.getInstance(if (mode == "ecb") "AES/ECB/PKCS5Padding" else "AES/CBC/PKCS5Padding")
                val keySpec = SecretKeySpec(keyBytes, "AES")
                if (mode == "ecb") {
                    cipher.init(Cipher.ENCRYPT_MODE, keySpec)
                } else {
                    val ivBytes = decodeKeyOrIv(str("iv"), str("ivEnc")).let {
                        if (it.size == 16) it else it.copyOf(16)
                    }
                    cipher.init(Cipher.ENCRYPT_MODE, keySpec, IvParameterSpec(ivBytes))
                }
                cipher.doFinal(str("text").toByteArray(Charsets.UTF_8)).toHex()
            }
            "aes_decrypt" -> {
                val keyBytes = decodeKeyOrIv(str("key"), str("keyEnc"))
                val mode = str("mode").lowercase().ifEmpty { "cbc" }
                val cipher = Cipher.getInstance(if (mode == "ecb") "AES/ECB/PKCS5Padding" else "AES/CBC/PKCS5Padding")
                val keySpec = SecretKeySpec(keyBytes, "AES")
                if (mode == "ecb") {
                    cipher.init(Cipher.DECRYPT_MODE, keySpec)
                } else {
                    val ivBytes = decodeKeyOrIv(str("iv"), str("ivEnc")).let {
                        if (it.size == 16) it else it.copyOf(16)
                    }
                    cipher.init(Cipher.DECRYPT_MODE, keySpec, IvParameterSpec(ivBytes))
                }
                val rawCipher = Base64.getDecoder().decode(str("cipherBase64"))
                cipher.doFinal(rawCipher).toHex()
            }
            else -> throw IllegalArgumentException("Unsupported crypto op: $op")
        }
    }

    private fun decodeKeyOrIv(raw: String, enc: String): ByteArray = when (enc.lowercase()) {
        "hex" -> hexToBytes(raw)
        "base64" -> Base64.getDecoder().decode(raw)
        else -> raw.toByteArray(Charsets.UTF_8)
    }

    private fun digestHex(algorithm: String, data: ByteArray): String =
        MessageDigest.getInstance(algorithm).digest(data).toHex()

    private fun ByteArray.toHex(): String = joinToString("") { "%02x".format(it) }

    private fun hexToBytes(hex: String): ByteArray {
        val clean = hex.replace(Regex("\\s+"), "")
        val out = ByteArray(clean.length / 2)
        for (i in out.indices) {
            out[i] = clean.substring(i * 2, i * 2 + 2).toInt(16).toByte()
        }
        return out
    }
}
