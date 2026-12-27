package com.hjz101.music.sync

import com.hjz101.music.model.PlayHistoryEntry
import com.hjz101.music.model.Track
import com.hjz101.music.model.UserPlaylist
import com.hjz101.music.remote.RemoteSourceConfig
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import java.io.ByteArrayOutputStream
import java.io.File
import java.security.MessageDigest
import java.security.SecureRandom
import java.time.Instant
import javax.crypto.Cipher
import javax.crypto.Mac
import javax.crypto.SecretKeyFactory
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.PBEKeySpec
import javax.crypto.spec.SecretKeySpec

enum class BackupKdfMode(val versionByte: Byte, val displayName: String) {
    /** Cross-platform iOS v1 format: iterated SHA-256 + HKDF-SHA256 + AES-256-GCM. */
    IOS_COMPAT_V1(1, "iOS/macOS 互通格式 (v1)"),
    /** Android native PBKDF2WithHmacSHA256 + AES-256-GCM (v2). */
    PBKDF2_HMAC_SHA256(2, "PBKDF2-HMAC-SHA256 (v2)")
}

sealed class BackupCryptoException(message: String) : Exception(message) {
    class EmptyPassword : BackupCryptoException("请输入加密口令")
    class InvalidPayload(detail: String = "备份文件格式无效") : BackupCryptoException(detail)
    class UnsupportedVersion(version: Int) : BackupCryptoException("不支持的加密备份版本（v$version）")
    class DecryptionFailed : BackupCryptoException("解密失败：密码错误或备份文件已损坏")
}

@Serializable
data class BackupPlaylistEntry(
    val id: String,
    val name: String,
    val tracks: List<Track> = emptyList()
)

@Serializable
data class BackupRemoteSourceEntry(
    val sourceId: String,
    val name: String,
    val kind: String,
    val baseUrl: String,
    val rootPath: String = "/",
    val username: String = ""
)

@Serializable
data class EncryptedBackupPayload(
    val schemaVersion: Int = CURRENT_SCHEMA_VERSION,
    val exportedAt: String = Instant.now().toString(),
    val favorites: List<Track> = emptyList(),
    val playlists: List<BackupPlaylistEntry> = emptyList(),
    val playHistory: List<PlayHistoryEntry> = emptyList(),
    val remoteSources: List<BackupRemoteSourceEntry> = emptyList(),
    val settings: Map<String, String> = emptyMap(),
    val lyricOffsets: Map<String, Double> = emptyMap(),
    val pluginSubscriptionUrls: List<String> = emptyList()
) {
    companion object {
        const val CURRENT_SCHEMA_VERSION = 2
    }
}

/**
 * AES-256-GCM encrypted backup engine supporting:
 * - Format v2 (`PBKDF2WithHmacSHA256` + AES-256-GCM with 41-byte AAD header)
 * - Format v1 (wire-compatible with iOS `LibraryBackupService.swift` iterated SHA-256 + HKDF-SHA256 + AES-256-GCM)
 *
 * Binary layout:
 * `[0..3]  Magic "XRNB" (0x58, 0x52, 0x4E, 0x42)`
 * `[4]     Format version (1 = iOS HKDF-SHA256, 2 = PBKDF2WithHmacSHA256)`
 * `[5..8]  KDF iteration count (32-bit big-endian)`
 * `[9..40] Random 32-byte salt`
 * `[41..52] Random 12-byte AES-GCM IV/nonce`
 * `[53..N] Ciphertext || 16-byte GCM authentication tag (AAD = bytes[0..40])`
 */
object EncryptedBackupEngine {
    const val ENCRYPTED_FILE_EXTENSION = "xinranbackup"
    const val DEFAULT_KDF_ITERATIONS = 60_000
    const val MIN_KDF_ITERATIONS = 1_000
    const val MAX_KDF_ITERATIONS = 2_000_000

    private val MAGIC = byteArrayOf(0x58, 0x52, 0x4E, 0x42) // "XRNB"
    private const val SALT_BYTES = 32
    private const val NONCE_BYTES = 12
    private const val GCM_TAG_BITS = 128
    private const val HEADER_BYTES = 4 + 1 + 4 + SALT_BYTES // 41 bytes
    private val IOS_HKDF_INFO = "xinran.backup.aes256gcm.v1".toByteArray(Charsets.UTF_8)

    private val secureRandom = SecureRandom()
    private val json = Json {
        ignoreUnknownKeys = true
        prettyPrint = true
        encodeDefaults = true
    }

    fun isEncryptedBackup(data: ByteArray): Boolean {
        if (data.size < MAGIC.size) return false
        for (i in MAGIC.indices) {
            if (data[i] != MAGIC[i]) return false
        }
        return true
    }

    fun encryptBytes(
        plaintext: ByteArray,
        password: String,
        iterations: Int = DEFAULT_KDF_ITERATIONS,
        kdfMode: BackupKdfMode = BackupKdfMode.PBKDF2_HMAC_SHA256
    ): ByteArray {
        val trimmed = password.trim()
        if (trimmed.isEmpty()) throw BackupCryptoException.EmptyPassword()
        val safeIterations = iterations.coerceIn(MIN_KDF_ITERATIONS, MAX_KDF_ITERATIONS)

        val salt = ByteArray(SALT_BYTES).also { secureRandom.nextBytes(it) }
        val nonce = ByteArray(NONCE_BYTES).also { secureRandom.nextBytes(it) }
        val header = buildHeader(kdfMode.versionByte, safeIterations, salt)
        val keyBytes = deriveKey(trimmed, salt, safeIterations, kdfMode)

        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, SecretKeySpec(keyBytes, "AES"), GCMParameterSpec(GCM_TAG_BITS, nonce))
        cipher.updateAAD(header)
        val ciphertextAndTag = cipher.doFinal(plaintext)

        val out = ByteArrayOutputStream(header.size + nonce.size + ciphertextAndTag.size)
        out.write(header)
        out.write(nonce)
        out.write(ciphertextAndTag)
        return out.toByteArray()
    }

    fun decryptBytes(encryptedData: ByteArray, password: String): ByteArray {
        val trimmed = password.trim()
        if (trimmed.isEmpty()) throw BackupCryptoException.EmptyPassword()
        if (encryptedData.size <= HEADER_BYTES + NONCE_BYTES + 16 || !isEncryptedBackup(encryptedData)) {
            throw BackupCryptoException.InvalidPayload()
        }

        val versionByte = encryptedData[4]
        val kdfMode = BackupKdfMode.entries.firstOrNull { it.versionByte == versionByte }
            ?: throw BackupCryptoException.UnsupportedVersion(versionByte.toInt() and 0xFF)

        val iterations = ((encryptedData[5].toInt() and 0xFF) shl 24) or
            ((encryptedData[6].toInt() and 0xFF) shl 16) or
            ((encryptedData[7].toInt() and 0xFF) shl 8) or
            (encryptedData[8].toInt() and 0xFF)
        if (iterations !in MIN_KDF_ITERATIONS..MAX_KDF_ITERATIONS) {
            throw BackupCryptoException.InvalidPayload("KDF 迭代次数非法")
        }

        val header = encryptedData.copyOfRange(0, HEADER_BYTES)
        val salt = encryptedData.copyOfRange(9, HEADER_BYTES)
        val nonce = encryptedData.copyOfRange(HEADER_BYTES, HEADER_BYTES + NONCE_BYTES)
        val ciphertextAndTag = encryptedData.copyOfRange(HEADER_BYTES + NONCE_BYTES, encryptedData.size)

        val keyBytes = deriveKey(trimmed, salt, iterations, kdfMode)
        return try {
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.DECRYPT_MODE, SecretKeySpec(keyBytes, "AES"), GCMParameterSpec(GCM_TAG_BITS, nonce))
            cipher.updateAAD(header)
            cipher.doFinal(ciphertextAndTag)
        } catch (_: Exception) {
            throw BackupCryptoException.DecryptionFailed()
        }
    }

    fun exportPayload(
        favorites: List<Track>,
        playlists: List<UserPlaylist>,
        playHistory: List<PlayHistoryEntry> = emptyList(),
        remoteSources: List<RemoteSourceConfig> = emptyList(),
        settings: Map<String, String> = emptyMap(),
        lyricOffsets: Map<String, Double> = emptyMap(),
        pluginSubscriptionUrls: List<String> = emptyList()
    ): EncryptedBackupPayload {
        return EncryptedBackupPayload(
            schemaVersion = EncryptedBackupPayload.CURRENT_SCHEMA_VERSION,
            exportedAt = Instant.now().toString(),
            favorites = favorites.map(::sanitizeTrack),
            playlists = playlists.map { pl ->
                BackupPlaylistEntry(id = pl.id, name = pl.name, tracks = pl.tracks.map(::sanitizeTrack))
            },
            playHistory = playHistory.map { it.copy(track = sanitizeTrack(it.track)) },
            remoteSources = remoteSources.map { src ->
                BackupRemoteSourceEntry(
                    sourceId = src.id,
                    name = src.name,
                    kind = src.kind.name,
                    baseUrl = src.baseUrl,
                    rootPath = src.rootPath,
                    username = src.username
                )
            },
            settings = settings,
            lyricOffsets = lyricOffsets.filterValues { it.isFinite() && kotlin.math.abs(it) >= 0.01 },
            pluginSubscriptionUrls = pluginSubscriptionUrls.distinct().sorted()
        )
    }

    fun encodePlainJson(payload: EncryptedBackupPayload): ByteArray =
        json.encodeToString(payload).toByteArray(Charsets.UTF_8)

    fun exportEncrypted(
        payload: EncryptedBackupPayload,
        password: String,
        iterations: Int = DEFAULT_KDF_ITERATIONS,
        kdfMode: BackupKdfMode = BackupKdfMode.PBKDF2_HMAC_SHA256
    ): ByteArray = encryptBytes(encodePlainJson(payload), password, iterations, kdfMode)

    fun importBackup(rawBytes: ByteArray, password: String? = null): EncryptedBackupPayload {
        val jsonBytes = if (isEncryptedBackup(rawBytes)) {
            val pwd = password?.trim().orEmpty()
            if (pwd.isEmpty()) throw BackupCryptoException.EmptyPassword()
            decryptBytes(rawBytes, pwd)
        } else {
            rawBytes
        }
        return runCatching {
            json.decodeFromString<EncryptedBackupPayload>(jsonBytes.toString(Charsets.UTF_8))
        }.getOrElse {
            throw BackupCryptoException.InvalidPayload("备份 JSON 解析失败：${it.message}")
        }
    }

    fun writeBackupToFile(targetDir: File, data: ByteArray, encrypted: Boolean): File {
        targetDir.mkdirs()
        val ext = if (encrypted) ENCRYPTED_FILE_EXTENSION else "json"
        val file = File(targetDir, "xinran-backup-${System.currentTimeMillis()}.$ext")
        val tmp = File(targetDir, "${file.name}.tmp")
        tmp.writeBytes(data)
        if (!tmp.renameTo(file)) {
            file.writeBytes(data)
            tmp.delete()
        }
        return file
    }

    private fun sanitizeTrack(track: Track): Track {
        val art = track.artworkUrl?.takeUnless { it.startsWith("file://", ignoreCase = true) }
        return track.copy(artworkUrl = art, rawPayloadJson = null)
    }

    private fun buildHeader(version: Byte, iterations: Int, salt: ByteArray): ByteArray {
        val out = ByteArrayOutputStream(HEADER_BYTES)
        out.write(MAGIC)
        out.write(version.toInt() and 0xFF)
        out.write((iterations ushr 24) and 0xFF)
        out.write((iterations ushr 16) and 0xFF)
        out.write((iterations ushr 8) and 0xFF)
        out.write(iterations and 0xFF)
        out.write(salt)
        return out.toByteArray()
    }

    private fun deriveKey(password: String, salt: ByteArray, iterations: Int, mode: BackupKdfMode): ByteArray {
        return when (mode) {
            BackupKdfMode.PBKDF2_HMAC_SHA256 -> {
                val spec = PBEKeySpec(password.toCharArray(), salt, iterations, 256)
                val factory = SecretKeyFactory.getInstance("PBKDF2WithHmacSHA256")
                factory.generateSecret(spec).encoded
            }
            BackupKdfMode.IOS_COMPAT_V1 -> deriveKeyIosCompatV1(password, salt, iterations)
        }
    }

    /**
     * Exact match of iOS `LibraryBackupService.deriveEncryptionKey`:
     * iterated SHA-256(salt || password) -> HKDF-SHA256(ikm, salt, info="xinran.backup.aes256gcm.v1", L=32).
     */
    private fun deriveKeyIosCompatV1(password: String, salt: ByteArray, iterations: Int): ByteArray {
        val sha256 = MessageDigest.getInstance("SHA-256")
        val passBytes = password.toByteArray(Charsets.UTF_8)
        sha256.update(salt)
        sha256.update(passBytes)
        var digest = sha256.digest()

        for (i in 1 until iterations) {
            sha256.reset()
            sha256.update(digest)
            sha256.update(salt)
            digest = sha256.digest()
        }

        // HKDF-Extract(salt, IKM)
        val prk = hmacSha256(salt, digest)
        // HKDF-Expand(PRK, info, 32) -> T(1) = HMAC(PRK, info || 0x01)
        val expandInput = ByteArray(IOS_HKDF_INFO.size + 1)
        System.arraycopy(IOS_HKDF_INFO, 0, expandInput, 0, IOS_HKDF_INFO.size)
        expandInput[IOS_HKDF_INFO.size] = 0x01
        return hmacSha256(prk, expandInput)
    }

    private fun hmacSha256(key: ByteArray, data: ByteArray): ByteArray {
        val mac = Mac.getInstance("HmacSHA256")
        mac.init(SecretKeySpec(key, "HmacSHA256"))
        return mac.doFinal(data)
    }
}
