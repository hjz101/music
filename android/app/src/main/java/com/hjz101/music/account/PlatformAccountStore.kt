package com.hjz101.music.account

import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.webkit.CookieManager
import com.hjz101.music.model.PlatformCode
import com.hjz101.music.plugin.LogRedactor
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import java.io.File
import java.security.KeyStore
import java.security.SecureRandom
import java.util.concurrent.ConcurrentHashMap
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

enum class OfficialPlatform(
    val code: String,
    val displayName: String,
    val shortMark: String,
    val cookieDomains: List<String>,
    val primaryLoginUrl: String,
    val supportsDirectApi: Boolean
) {
    WY(
        code = "wy",
        displayName = "网易云音乐",
        shortMark = "网",
        cookieDomains = listOf("163.com", "music.163.com"),
        primaryLoginUrl = "https://music.163.com/m/login",
        supportsDirectApi = true
    ),
    TX(
        code = "tx",
        displayName = "QQ 音乐",
        shortMark = "Q",
        cookieDomains = listOf("qq.com", "y.qq.com"),
        primaryLoginUrl = "https://y.qq.com/",
        supportsDirectApi = true
    ),
    KG(
        code = "kg",
        displayName = "酷狗音乐",
        shortMark = "狗",
        cookieDomains = listOf("kugou.com"),
        primaryLoginUrl = "https://www.kugou.com/",
        supportsDirectApi = false
    ),
    KW(
        code = "kw",
        displayName = "酷我音乐",
        shortMark = "我",
        cookieDomains = listOf("kuwo.cn"),
        primaryLoginUrl = "https://www.kuwo.cn/",
        supportsDirectApi = false
    ),
    MG(
        code = "mg",
        displayName = "咪咕音乐",
        shortMark = "咪",
        cookieDomains = listOf("migu.cn"),
        primaryLoginUrl = "https://passport.migu.cn/login?sourceid=220001&apptype=0&forceAuthn=false&isPassive=false&authType=MiguPassport&display=web&callbackURL=https%3A%2F%2Fmusic.migu.cn%2Fv3",
        supportsDirectApi = false
    ),
    QS(
        code = "qs",
        displayName = "汽水音乐",
        shortMark = "汽",
        cookieDomains = listOf("qishui.com", "douyin.com"),
        primaryLoginUrl = "https://www.qishui.com/",
        supportsDirectApi = false
    );

    companion object {
        val allSupported: List<OfficialPlatform> = entries

        fun fromCode(raw: String?): OfficialPlatform? {
            val normalized = PlatformCode.normalize(raw) ?: return null
            return entries.firstOrNull { it.code == normalized }
        }
    }
}

/**
 * Thread-safe in-memory cookie cache hydrated from encrypted on-disk storage.
 * Raw cookies are never included in diagnostic logs or serialized metadata.
 */
class PlatformCookieVault {
    companion object {
        val shared = PlatformCookieVault()

        fun extractCookieValue(name: String, cookieHeader: String): String? {
            for (rawPair in cookieHeader.split(';')) {
                val pair = rawPair.trim()
                val eq = pair.indexOf('=')
                if (eq <= 0) continue
                val key = pair.substring(0, eq).trim()
                if (key.equals(name, ignoreCase = true)) {
                    val value = pair.substring(eq + 1).trim()
                    if (value.isNotEmpty()) return value
                }
            }
            return null
        }

        fun hasAuthenticatedCookie(cookieHeader: String, platformCode: String): Boolean {
            val code = PlatformCode.normalize(platformCode) ?: return false
            fun hasNonEmpty(names: List<String>): Boolean = names.any { name ->
                val v = extractCookieValue(name, cookieHeader)?.trim().orEmpty()
                v.isNotEmpty() && v != "0" && !v.equals("null", ignoreCase = true)
            }
            return when (code) {
                "wy" -> hasNonEmpty(listOf("MUSIC_U"))
                "tx" -> hasNonEmpty(listOf("qqmusic_key", "qm_keyst", "p_skey", "skey")) &&
                    hasNonEmpty(listOf("uin", "p_uin", "wxuin", "euin"))
                "kg" -> hasNonEmpty(listOf("KugooID", "t", "kuGoo", "userid"))
                "kw" -> hasNonEmpty(listOf("userid", "websid", "uid"))
                "mg" -> hasNonEmpty(listOf("migu_music_status", "migumusic_token", "SESSION", "userId", "migu_cookie_id"))
                "qs" -> hasNonEmpty(listOf("sessionid", "sessionid_ss", "sid_tt", "uid_tt", "passport_auth_status"))
                else -> cookieHeader.trim().isNotEmpty()
            }
        }

        fun redactCookieHeader(cookieHeader: String?): String {
            if (cookieHeader.isNullOrBlank()) return "<none>"
            val keys = cookieHeader.split(';')
                .mapNotNull { part ->
                    val eq = part.indexOf('=')
                    if (eq > 0) part.substring(0, eq).trim().takeIf { it.isNotEmpty() } else null
                }
                .distinct()
            if (keys.isEmpty()) return "<redacted>"
            return keys.joinToString("; ") { "$it=<redacted>" }
        }
    }

    private val cookiesByPlatform = ConcurrentHashMap<String, String>()

    fun setCookie(platformCode: String, cookieHeader: String?) {
        val code = PlatformCode.normalize(platformCode) ?: return
        val cleaned = cookieHeader?.trim().orEmpty()
        if (cleaned.isEmpty()) {
            cookiesByPlatform.remove(code)
        } else {
            cookiesByPlatform[code] = cleaned
        }
    }

    fun cookieHeader(platformCode: String): String? {
        val code = PlatformCode.normalize(platformCode) ?: return null
        return cookiesByPlatform[code]
    }

    fun hasCookie(platformCode: String): Boolean = !cookieHeader(platformCode).isNullOrBlank()

    fun cookieValue(name: String, platformCode: String): String? {
        val header = cookieHeader(platformCode) ?: return null
        return extractCookieValue(name, header)
    }

    fun snapshot(): Map<String, String> = HashMap(cookiesByPlatform)

    fun removeAll() {
        cookiesByPlatform.clear()
    }
}

@Serializable
data class PlatformAccountSession(
    val platformCode: String,
    val userId: String? = null,
    val nickname: String,
    val avatarUrl: String? = null,
    val vipType: Int = 0,
    val isVipHint: Boolean = vipType > 0,
    val updatedAtMs: Long = System.currentTimeMillis()
)

@Serializable
private data class AccountMetadataPayload(
    val sessions: Map<String, PlatformAccountSession> = emptyMap(),
    val preferOfficialAccountPlayback: Boolean = true,
    val syncLikesBackToOfficialAccount: Boolean = false
)

data class RedactedAccountStatus(
    val platformCode: String,
    val displayName: String,
    val isLoggedIn: Boolean,
    val nickname: String?,
    val vipType: Int,
    val hasCookie: Boolean,
    val redactedCookieKeys: String,
    val updatedAtMs: Long?
)

/**
 * AES-256-GCM cipher backed by AndroidKeyStore when available, gracefully falling back to
 * an app-private random 256-bit key file with owner-only permissions in JVM/test environments.
 */
internal class AccountSecretCipher(
    private val storageDir: File,
    private val keyAlias: String = "xinran_platform_accounts_aes256_gcm_v1"
) {
    private val fallbackKeyFile = File(storageDir, ".platform_accounts.key")
    private val random = SecureRandom()

    companion object {
        private const val FORMAT_VERSION: Byte = 1
        private const val GCM_IV_BYTES = 12
        private const val GCM_TAG_BITS = 128
    }

    fun encrypt(plainBytes: ByteArray): ByteArray {
        val key = resolveOrCreateKey()
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        val iv = ByteArray(GCM_IV_BYTES)
        // AndroidKeyStore keys disallow caller-supplied IVs when randomized encryption is required;
        // let JCA generate the IV if caller-provided IV is rejected.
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

    fun decrypt(blob: ByteArray): ByteArray {
        if (blob.size <= 1 + GCM_IV_BYTES + 16) {
            throw IllegalArgumentException("Encrypted cookie blob too short")
        }
        if (blob[0] != FORMAT_VERSION) {
            throw IllegalArgumentException("Unsupported encrypted cookie format version: ${blob[0]}")
        }
        val iv = blob.copyOfRange(1, 1 + GCM_IV_BYTES)
        val ciphertext = blob.copyOfRange(1 + GCM_IV_BYTES, blob.size)
        val key = resolveOrCreateKey()
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(GCM_TAG_BITS, iv))
        return cipher.doFinal(ciphertext)
    }

    private fun resolveOrCreateKey(): SecretKey {
        // Attempt Android Keystore first (works on Android devices API 26+)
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

        // Fallback for JVM tests or devices with broken Keystore: owner-only random 256-bit AES key
        storageDir.mkdirs()
        if (fallbackKeyFile.exists() && fallbackKeyFile.length() == 32L) {
            return SecretKeySpec(fallbackKeyFile.readBytes(), "AES")
        }
        val raw = ByteArray(32).also { random.nextBytes(it) }
        val tmp = File(storageDir, ".platform_accounts.key.tmp")
        tmp.writeBytes(raw)
        tmp.setReadable(false, false)
        tmp.setWritable(false, false)
        tmp.setReadable(true, true)
        tmp.setWritable(true, true)
        if (!tmp.renameTo(fallbackKeyFile)) {
            fallbackKeyFile.writeBytes(raw)
            tmp.delete()
        }
        fallbackKeyFile.setReadable(false, false)
        fallbackKeyFile.setWritable(false, false)
        fallbackKeyFile.setReadable(true, true)
        fallbackKeyFile.setWritable(true, true)
        return SecretKeySpec(raw, "AES")
    }
}

/**
 * Persistent encrypted store for 6-platform official accounts (wy/tx/kg/kw/mg/qs).
 * - Public session metadata (nickname, avatarUrl, vipType, updatedAt) lives in `platform_accounts_meta.json`.
 * - Sensitive cookies live exclusively in AES-256-GCM encrypted `platform_cookies.enc` and hydrated into [vault].
 */
class PlatformAccountStore(
    private val storageDir: File,
    val vault: PlatformCookieVault = PlatformCookieVault.shared
) {
    private val json = Json { ignoreUnknownKeys = true; prettyPrint = true; encodeDefaults = true }
    private val mutex = Mutex()
    private val cipher = AccountSecretCipher(storageDir)

    private val metadataFile = File(storageDir, "platform_accounts_meta.json")
    private val encryptedCookiesFile = File(storageDir, "platform_cookies.enc")

    private val _sessions = MutableStateFlow<Map<String, PlatformAccountSession>>(emptyMap())
    val sessions: StateFlow<Map<String, PlatformAccountSession>> = _sessions.asStateFlow()

    private val _preferOfficialPlayback = MutableStateFlow(true)
    val preferOfficialPlayback: StateFlow<Boolean> = _preferOfficialPlayback.asStateFlow()

    private val _syncLikesBack = MutableStateFlow(false)
    val syncLikesBack: StateFlow<Boolean> = _syncLikesBack.asStateFlow()

    private val _keystoreLoadError = MutableStateFlow<String?>(null)
    val keystoreLoadError: StateFlow<String?> = _keystoreLoadError.asStateFlow()

    init {
        storageDir.mkdirs()
        loadInitialState()
    }

    fun session(platformCode: String): PlatformAccountSession? {
        val code = PlatformCode.normalize(platformCode) ?: return null
        return _sessions.value[code]
    }

    fun loggedInPlatforms(): List<OfficialPlatform> =
        OfficialPlatform.allSupported.filter { _sessions.value.containsKey(it.code) }

    fun cookieHeader(platformCode: String): String? = vault.cookieHeader(platformCode)

    suspend fun saveAccount(session: PlatformAccountSession, cookieHeader: String) = mutex.withLock {
        val code = PlatformCode.normalize(session.platformCode)
            ?: throw IllegalArgumentException("不支持的平台代码：${session.platformCode}")
        val cleanedCookie = cookieHeader.trim()
        require(cleanedCookie.isNotEmpty()) { "Cookie 不能为空" }

        val normalizedSession = session.copy(
            platformCode = code,
            isVipHint = session.isVipHint || session.vipType > 0,
            updatedAtMs = if (session.updatedAtMs > 0L) session.updatedAtMs else System.currentTimeMillis()
        )
        vault.setCookie(code, cleanedCookie)
        _sessions.update { it + (code to normalizedSession) }
        _keystoreLoadError.value = null
        persistLocked()
    }

    suspend fun logout(platformCode: String) = mutex.withLock {
        val code = PlatformCode.normalize(platformCode) ?: return@withLock
        vault.setCookie(code, null)
        _sessions.update { it - code }
        clearWebViewCookiesForPlatform(OfficialPlatform.fromCode(code))
        persistLocked()
    }

    suspend fun clearAll() = mutex.withLock {
        vault.removeAll()
        _sessions.value = emptyMap()
        _keystoreLoadError.value = null
        clearAllWebViewCookies()
        withContext(Dispatchers.IO) {
            if (encryptedCookiesFile.exists()) encryptedCookiesFile.delete()
            persistMetadataOnlyLocked()
        }
    }

    suspend fun setPreferOfficialPlayback(enabled: Boolean) = mutex.withLock {
        _preferOfficialPlayback.value = enabled
        withContext(Dispatchers.IO) { persistMetadataOnlyLocked() }
    }

    suspend fun setSyncLikesBack(enabled: Boolean) = mutex.withLock {
        _syncLikesBack.value = enabled
        withContext(Dispatchers.IO) { persistMetadataOnlyLocked() }
    }

    /**
     * Returns redacted diagnostic status safe to display in UI logs or share in bug reports.
     */
    fun redactedStatuses(): List<RedactedAccountStatus> =
        OfficialPlatform.allSupported.map { platform ->
            val s = _sessions.value[platform.code]
            val cookie = vault.cookieHeader(platform.code)
            RedactedAccountStatus(
                platformCode = platform.code,
                displayName = platform.displayName,
                isLoggedIn = s != null && !cookie.isNullOrBlank(),
                nickname = s?.nickname,
                vipType = s?.vipType ?: 0,
                hasCookie = !cookie.isNullOrBlank(),
                redactedCookieKeys = PlatformCookieVault.redactCookieHeader(cookie),
                updatedAtMs = s?.updatedAtMs
            )
        }

    fun redactedStatusSummary(): String {
        val loadErr = _keystoreLoadError.value
        val statuses = redactedStatuses()
        val logged = statuses.filter { it.isLoggedIn }
        val rawSummary = when {
            !loadErr.isNullOrBlank() -> "平台账号：$loadErr"
            logged.isEmpty() -> "平台账号：未登录（0/6）"
            else -> {
                val detail = logged.joinToString(", ") { st ->
                    "${st.platformCode}:${st.nickname.orEmpty()}[vip=${st.vipType},keys=${st.redactedCookieKeys}]"
                }
                "平台账号：已登录 ${logged.size}/6 ($detail)"
            }
        }
        return LogRedactor.redact(rawSummary)
    }

    private fun loadInitialState() {
        var loadedSessions: Map<String, PlatformAccountSession> = emptyMap()
        if (metadataFile.exists()) {
            runCatching {
                val payload = json.decodeFromString<AccountMetadataPayload>(metadataFile.readText(Charsets.UTF_8))
                loadedSessions = payload.sessions
                _preferOfficialPlayback.value = payload.preferOfficialAccountPlayback
                _syncLikesBack.value = payload.syncLikesBackToOfficialAccount
            }
        }
        if (encryptedCookiesFile.exists()) {
            val decryptedResult = runCatching {
                val plain = cipher.decrypt(encryptedCookiesFile.readBytes())
                json.decodeFromString<Map<String, String>>(plain.toString(Charsets.UTF_8))
            }
            decryptedResult.onSuccess { cookieMap ->
                cookieMap.forEach { (code, cookie) ->
                    vault.setCookie(code, cookie)
                }
                _sessions.value = loadedSessions.filterKeys { vault.hasCookie(it) }
                _keystoreLoadError.value = null
            }.onFailure {
                // Surface keystore/decryption failure and do NOT keep stale logged-in sessions without valid cookies.
                vault.removeAll()
                _sessions.value = emptyMap()
                _keystoreLoadError.value = "密钥库解密失败，已重置过期会话，请重新登录平台账号"
            }
        } else {
            // No encrypted cookie file exists; clear any stale metadata-only sessions.
            _sessions.value = emptyMap()
            if (loadedSessions.isNotEmpty()) {
                _keystoreLoadError.value = "未找到加密凭证文件，请重新登录平台账号"
            }
        }
    }

    private fun clearWebViewCookiesForPlatform(platform: OfficialPlatform?) {
        runCatching {
            val cm = CookieManager.getInstance() ?: return
            if (platform == null) {
                cm.removeAllCookies(null)
                cm.flush()
                return
            }
            for (domain in platform.cookieDomains) {
                val url = "https://$domain"
                val existing = cm.getCookie(url).orEmpty()
                if (existing.isNotBlank()) {
                    for (pair in existing.split(';')) {
                        val name = pair.substringBefore('=').trim()
                        if (name.isNotEmpty()) {
                            cm.setCookie(url, "$name=; Max-Age=0; Path=/")
                            cm.setCookie(url, "$name=; Max-Age=0; Domain=.$domain; Path=/")
                        }
                    }
                }
            }
            cm.flush()
        }
    }

    private fun clearAllWebViewCookies() {
        runCatching {
            val cm = CookieManager.getInstance() ?: return
            cm.removeAllCookies(null)
            cm.flush()
        }
    }

    private suspend fun persistLocked() = withContext(Dispatchers.IO) {
        persistMetadataOnlyLocked()
        val cookieMap = vault.snapshot()
        if (cookieMap.isEmpty()) {
            if (encryptedCookiesFile.exists()) encryptedCookiesFile.delete()
        } else {
            val plainBytes = json.encodeToString(cookieMap).toByteArray(Charsets.UTF_8)
            val encrypted = cipher.encrypt(plainBytes)
            writeAtomicBytes(encryptedCookiesFile, encrypted)
        }
    }

    private fun persistMetadataOnlyLocked() {
        val payload = AccountMetadataPayload(
            sessions = _sessions.value,
            preferOfficialAccountPlayback = _preferOfficialPlayback.value,
            syncLikesBackToOfficialAccount = _syncLikesBack.value
        )
        val bytes = json.encodeToString(payload).toByteArray(Charsets.UTF_8)
        writeAtomicBytes(metadataFile, bytes)
    }

    private fun writeAtomicBytes(target: File, data: ByteArray) {
        storageDir.mkdirs()
        val tmp = File(storageDir, "${target.name}.tmp")
        tmp.writeBytes(data)
        tmp.setReadable(false, false)
        tmp.setWritable(false, false)
        tmp.setReadable(true, true)
        tmp.setWritable(true, true)
        if (!tmp.renameTo(target)) {
            target.writeBytes(data)
            tmp.delete()
        }
        target.setReadable(false, false)
        target.setWritable(false, false)
        target.setReadable(true, true)
        target.setWritable(true, true)
    }
}
