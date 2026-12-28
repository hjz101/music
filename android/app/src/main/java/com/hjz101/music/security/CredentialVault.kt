package com.hjz101.music.security

import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import java.io.File
import java.security.KeyStore
import java.security.SecureRandom
import java.util.Base64
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

/**
 * Reusable AES-256-GCM at-rest secret vault backed by AndroidKeyStore when available,
 * with an owner-only private 256-bit key file fallback for JVM unit tests / unsupported devices.
 *
 * Encrypted values use the tagged format `enc:v1:<base64(version || 12-byte IV || ciphertext || 16-byte GCM tag)>`.
 * Unprefixed legacy plaintext strings are returned as-is by [decryptSecret] so callers can migrate transparently.
 */
class CredentialVault(
    private val storageDir: File,
    private val keyAlias: String = DEFAULT_KEY_ALIAS
) {
    private val fallbackKeyFile = File(storageDir, ".credential_vault.key")
    private val random = SecureRandom()
    private val keyLock = Any()

    fun isEncrypted(stored: String): Boolean = stored.startsWith(ENC_PREFIX)

    fun encryptSecret(plaintext: String): String {
        if (plaintext.isEmpty()) return ""
        if (isEncrypted(plaintext)) return plaintext
        val encrypted = encryptBytes(plaintext.toByteArray(Charsets.UTF_8))
        return ENC_PREFIX + Base64.getEncoder().encodeToString(encrypted)
    }

    fun decryptSecret(stored: String): String {
        if (stored.isEmpty()) return ""
        if (!isEncrypted(stored)) return stored
        val encoded = stored.removePrefix(ENC_PREFIX)
        val blob = Base64.getDecoder().decode(encoded)
        return decryptBytes(blob).toString(Charsets.UTF_8)
    }

    fun encryptBytes(plainBytes: ByteArray): ByteArray {
        val key = resolveOrCreateKey()
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        val iv = ByteArray(GCM_IV_BYTES)
        val actualIv = try {
            random.nextBytes(iv)
            cipher.init(Cipher.ENCRYPT_MODE, key, GCMParameterSpec(GCM_TAG_BITS, iv))
            iv
        } catch (_: Throwable) {
            cipher.init(Cipher.ENCRYPT_MODE, key)
            cipher.iv
        }
        require(actualIv.size == GCM_IV_BYTES) { "Unexpected GCM IV length: ${actualIv.size}" }
        val ciphertext = cipher.doFinal(plainBytes)
        val out = ByteArray(1 + GCM_IV_BYTES + ciphertext.size)
        out[0] = FORMAT_VERSION
        System.arraycopy(actualIv, 0, out, 1, GCM_IV_BYTES)
        System.arraycopy(ciphertext, 0, out, 1 + GCM_IV_BYTES, ciphertext.size)
        return out
    }

    fun decryptBytes(blob: ByteArray): ByteArray {
        if (blob.size <= 1 + GCM_IV_BYTES + 16) {
            throw IllegalArgumentException("Encrypted credential blob too short")
        }
        if (blob[0] != FORMAT_VERSION) {
            throw IllegalArgumentException("Unsupported credential format version: ${blob[0]}")
        }
        val iv = blob.copyOfRange(1, 1 + GCM_IV_BYTES)
        val ciphertext = blob.copyOfRange(1 + GCM_IV_BYTES, blob.size)
        val key = resolveOrCreateKey()
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(GCM_TAG_BITS, iv))
        return cipher.doFinal(ciphertext)
    }

    private fun resolveOrCreateKey(): SecretKey = synchronized(keyLock) {
        val ksKey = runCatching {
            val ks = KeyStore.getInstance("AndroidKeyStore")
            ks.load(null)
            (ks.getKey(keyAlias, null) as? SecretKey) ?: run {
                val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
                val spec = KeyGenParameterSpec.Builder(
                    keyAlias,
                    KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT
                )
                    .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                    .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                    .setKeySize(256)
                    .build()
                generator.init(spec)
                generator.generateKey()
            }
        }.getOrNull()
        if (ksKey != null) return ksKey

        storageDir.mkdirs()
        if (fallbackKeyFile.exists() && fallbackKeyFile.length() == 32L) {
            return SecretKeySpec(fallbackKeyFile.readBytes(), "AES")
        }
        val raw = ByteArray(32).also { random.nextBytes(it) }
        val tmp = File(storageDir, ".credential_vault.key.tmp")
        tmp.writeBytes(raw)
        applyOwnerOnlyPermissions(tmp)
        if (!tmp.renameTo(fallbackKeyFile)) {
            fallbackKeyFile.writeBytes(raw)
            tmp.delete()
        }
        applyOwnerOnlyPermissions(fallbackKeyFile)
        return SecretKeySpec(raw, "AES")
    }

    companion object {
        const val DEFAULT_KEY_ALIAS = "xinran_credential_vault_aes256_gcm_v1"
        const val ENC_PREFIX = "enc:v1:"
        private const val FORMAT_VERSION: Byte = 1
        private const val GCM_IV_BYTES = 12
        private const val GCM_TAG_BITS = 128

        fun applyOwnerOnlyPermissions(file: File) {
            file.setReadable(false, false)
            file.setWritable(false, false)
            file.setReadable(true, true)
            file.setWritable(true, true)
        }

        fun writeAtomicOwnerOnlyText(file: File, content: String) {
            file.parentFile?.mkdirs()
            val tmp = File(file.parentFile, "${file.name}.tmp")
            tmp.writeText(content, Charsets.UTF_8)
            applyOwnerOnlyPermissions(tmp)
            if (!tmp.renameTo(file)) {
                file.writeText(content, Charsets.UTF_8)
                tmp.delete()
            }
            applyOwnerOnlyPermissions(file)
        }
    }
}
