package com.hjz101.music.remote

import com.hjz101.music.model.Track
import com.hjz101.music.plugin.LogRedactor
import com.hjz101.music.security.CredentialVault
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import java.io.BufferedInputStream
import java.io.ByteArrayOutputStream
import java.io.DataInputStream
import java.io.File
import java.io.OutputStream
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.ServerSocket
import java.net.Socket
import java.net.URI
import java.net.URLDecoder
import java.net.URLEncoder
import java.security.SecureRandom
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap

// MARK: - Errors & Models

sealed class Smb2Exception(message: String) : Exception(message) {
    class InvalidEndpoint(detail: String) :
        Smb2Exception("SMB 地址无效：$detail（格式示例：smb://192.168.1.10/music）")
    class ConnectionFailed(detail: String) :
        Smb2Exception("无法连接到 SMB 服务器：${LogRedactor.redact(detail)}")
    class Timeout : Smb2Exception("SMB 连接或读取超时，请确认设备处于同一局域网且 445 端口可达")
    class MalformedPacket(detail: String) : Smb2Exception("SMB2 协议数据包异常：$detail")
    class UnsupportedDialect(dialect: Int) :
        Smb2Exception("服务器不支持 SMB2/3 协议版本（0x%04X）".format(dialect))
    class AuthenticationFailed(detail: String) : Smb2Exception("SMB 登录认证失败：$detail")
    class EncryptionRequired :
        Smb2Exception("该 SMB 共享强制要求 SMB3 会话加密。请在 NAS 设置中将加密级别设为“可选/自动”。")
    class NtStatus(val code: Long, context: String) :
        Smb2Exception("SMB 操作失败（%s, NTSTATUS 0x%08X）".format(context, code))
    class NotConnected : Smb2Exception("SMB 会话尚未建立")
    class InvalidPath : Smb2Exception("SMB 路径无效或包含非法跳转字符")
}

data class Smb2Endpoint(
    val host: String,
    val port: Int = 445,
    val share: String,
    val baseSubpath: String = ""
) {
    val treeConnectUnc: String get() = "\\\\$host\\$share"

    companion object {
        fun parse(smbUrl: String, basePath: String = "/"): Smb2Endpoint {
            val uri = runCatching { URI(smbUrl.trim()) }.getOrNull()
                ?: throw Smb2Exception.InvalidEndpoint("URL 格式无法解析")
            if (!uri.scheme.equals("smb", ignoreCase = true)) {
                throw Smb2Exception.InvalidEndpoint("仅支持 smb:// 协议")
            }
            val host = uri.host?.takeIf { it.isNotBlank() }
                ?: throw Smb2Exception.InvalidEndpoint("缺少主机地址")
            val port = if (uri.port > 0) {
                if (uri.port !in 1..65535) throw Smb2Exception.InvalidEndpoint("端口号无效")
                uri.port
            } else {
                445
            }

            val urlSegments = (uri.path ?: "").split('/').filter { it.isNotEmpty() }
            val extraSegments = basePath.split('/').filter { it.isNotEmpty() }

            val share: String
            val subSegments: List<String>
            if (urlSegments.isNotEmpty()) {
                share = urlSegments.first()
                val urlSub = urlSegments.drop(1)
                subSegments = when {
                    extraSegments.isNotEmpty() && urlSub.isEmpty() -> extraSegments
                    extraSegments.isNotEmpty() -> {
                        if (extraSegments.size >= urlSub.size && extraSegments.subList(0, urlSub.size) == urlSub) {
                            extraSegments
                        } else {
                            urlSub + extraSegments
                        }
                    }
                    else -> urlSub
                }
            } else if (extraSegments.isNotEmpty()) {
                share = extraSegments.first()
                subSegments = extraSegments.drop(1)
            } else {
                throw Smb2Exception.InvalidEndpoint("缺少共享目录名称（例如 smb://192.168.1.10/music）")
            }

            for (seg in listOf(share) + subSegments) {
                if (seg == "." || seg == ".." || seg.contains('\\')) {
                    throw Smb2Exception.InvalidPath()
                }
            }

            return Smb2Endpoint(
                host = host,
                port = port,
                share = share,
                baseSubpath = subSegments.joinToString("/")
            )
        }
    }
}

data class Smb2DirectoryEntry(
    val name: String,
    val size: Long,
    val fileAttributes: Long
) {
    val isDirectory: Boolean get() = (fileAttributes and 0x0000_0010L) != 0L
}

data class Smb2FileId(
    val persistent: Long,
    val volatile: Long
) {
    fun toBytes(): ByteArray {
        val out = ByteArrayOutputStream(16)
        Smb2Binary.writeUInt64LE(out, persistent)
        Smb2Binary.writeUInt64LE(out, volatile)
        return out.toByteArray()
    }

    companion object {
        fun fromBytes(data: ByteArray, offset: Int): Smb2FileId? {
            if (offset < 0 || offset + 16 > data.size) return null
            return Smb2FileId(
                persistent = Smb2Binary.readInt64LE(data, offset),
                volatile = Smb2Binary.readInt64LE(data, offset + 8)
            )
        }
    }
}

data class Smb2OpenFile(
    val fileId: Smb2FileId,
    val fileSize: Long,
    val fileAttributes: Long
)

// MARK: - Little-Endian Binary Helpers

object Smb2Binary {
    fun writeUInt16LE(out: ByteArrayOutputStream, v: Int) {
        out.write(v and 0xFF)
        out.write((v ushr 8) and 0xFF)
    }

    fun writeUInt32LE(out: ByteArrayOutputStream, v: Long) {
        out.write((v and 0xFF).toInt())
        out.write(((v ushr 8) and 0xFF).toInt())
        out.write(((v ushr 16) and 0xFF).toInt())
        out.write(((v ushr 24) and 0xFF).toInt())
    }

    fun writeUInt64LE(out: ByteArrayOutputStream, v: Long) {
        writeUInt32LE(out, v and 0xFFFF_FFFFL)
        writeUInt32LE(out, (v ushr 32) and 0xFFFF_FFFFL)
    }

    fun readUInt16LE(data: ByteArray, offset: Int): Int {
        return (data[offset].toInt() and 0xFF) or
            ((data[offset + 1].toInt() and 0xFF) shl 8)
    }

    fun readUInt32LE(data: ByteArray, offset: Int): Long {
        return (data[offset].toLong() and 0xFFL) or
            ((data[offset + 1].toLong() and 0xFFL) shl 8) or
            ((data[offset + 2].toLong() and 0xFFL) shl 16) or
            ((data[offset + 3].toLong() and 0xFFL) shl 24)
    }

    fun readInt64LE(data: ByteArray, offset: Int): Long {
        val lo = readUInt32LE(data, offset)
        val hi = readUInt32LE(data, offset + 4)
        return lo or (hi shl 32)
    }

    fun utf16LE(text: String): ByteArray = text.toByteArray(Charsets.UTF_16LE)

    fun decodeUtf16LE(bytes: ByteArray): String = String(bytes, Charsets.UTF_16LE)
}

// MARK: - Pure-Kotlin MD4, MD5, HMAC-MD5 & NTLMv2 (matching iOS SMB2Crypto)

object Smb2Crypto {
    private val secureRandom = SecureRandom()

    /** Pure-Kotlin RFC 1320 MD4 hash (16 bytes). */
    fun md4(data: ByteArray): ByteArray {
        val bitLen = data.size.toLong() * 8L
        val padLen = ((56 - (data.size + 1) % 64) + 64) % 64
        val msg = ByteArray(data.size + 1 + padLen + 8)
        System.arraycopy(data, 0, msg, 0, data.size)
        msg[data.size] = 0x80.toByte()
        for (i in 0 until 8) {
            msg[msg.size - 8 + i] = ((bitLen ushr (i * 8)) and 0xFFL).toByte()
        }

        var a = 0x67452301
        var b = 0xEFCDAB89.toInt()
        var c = 0x98BADCFE.toInt()
        var d = 0x10325476

        fun rotl(x: Int, s: Int): Int = (x shl s) or (x ushr (32 - s))
        fun f(x: Int, y: Int, z: Int): Int = (x and y) or (x.inv() and z)
        fun g(x: Int, y: Int, z: Int): Int = (x and y) or (x and z) or (y and z)
        fun h(x: Int, y: Int, z: Int): Int = x xor y xor z

        val x = IntArray(16)
        var chunk = 0
        while (chunk < msg.size) {
            for (i in 0 until 16) {
                val idx = chunk + i * 4
                x[i] = (msg[idx].toInt() and 0xFF) or
                    ((msg[idx + 1].toInt() and 0xFF) shl 8) or
                    ((msg[idx + 2].toInt() and 0xFF) shl 16) or
                    ((msg[idx + 3].toInt() and 0xFF) shl 24)
            }
            val aa = a; val bb = b; val cc = c; val dd = d

            for (i in intArrayOf(0, 4, 8, 12)) {
                a = rotl(a + f(b, c, d) + x[i], 3)
                d = rotl(d + f(a, b, c) + x[i + 1], 7)
                c = rotl(c + f(d, a, b) + x[i + 2], 11)
                b = rotl(b + f(c, d, a) + x[i + 3], 19)
            }
            val k2 = 0x5A827999
            for (i in 0 until 4) {
                a = rotl(a + g(b, c, d) + x[i] + k2, 3)
                d = rotl(d + g(a, b, c) + x[i + 4] + k2, 5)
                c = rotl(c + g(d, a, b) + x[i + 8] + k2, 9)
                b = rotl(b + g(c, d, a) + x[i + 12] + k2, 13)
            }
            val k3 = 0x6ED9EBA1
            for (i in intArrayOf(0, 2, 1, 3)) {
                a = rotl(a + h(b, c, d) + x[i] + k3, 3)
                d = rotl(d + h(a, b, c) + x[i + 8] + k3, 9)
                c = rotl(c + h(d, a, b) + x[i + 4] + k3, 11)
                b = rotl(b + h(c, d, a) + x[i + 12] + k3, 15)
            }
            a += aa; b += bb; c += cc; d += dd
            chunk += 64
        }

        val out = ByteArrayOutputStream(16)
        Smb2Binary.writeUInt32LE(out, a.toLong() and 0xFFFF_FFFFL)
        Smb2Binary.writeUInt32LE(out, b.toLong() and 0xFFFF_FFFFL)
        Smb2Binary.writeUInt32LE(out, c.toLong() and 0xFFFF_FFFFL)
        Smb2Binary.writeUInt32LE(out, d.toLong() and 0xFFFF_FFFFL)
        return out.toByteArray()
    }

    fun md5(data: ByteArray): ByteArray =
        java.security.MessageDigest.getInstance("MD5").digest(data)

    fun hmacMd5(key: ByteArray, message: ByteArray): ByteArray {
        val blockSize = 64
        val k = if (key.size > blockSize) md5(key) else key
        val padded = ByteArray(blockSize)
        System.arraycopy(k, 0, padded, 0, k.size)
        val ipad = ByteArray(blockSize + message.size)
        val opad = ByteArray(blockSize + 16)
        for (i in 0 until blockSize) {
            ipad[i] = (padded[i].toInt() xor 0x36).toByte()
            opad[i] = (padded[i].toInt() xor 0x5C).toByte()
        }
        System.arraycopy(message, 0, ipad, blockSize, message.size)
        val inner = md5(ipad)
        System.arraycopy(inner, 0, opad, blockSize, 16)
        return md5(opad)
    }

    fun ntHash(password: String): ByteArray = md4(Smb2Binary.utf16LE(password))

    fun ntlmv2Hash(username: String, domain: String, password: String): ByteArray {
        val key = ntHash(password)
        val identity = Smb2Binary.utf16LE(username.uppercase() + domain)
        return hmacMd5(key, identity)
    }

    fun ntProofStr(responseKeyNt: ByteArray, serverChallenge: ByteArray, tempBlob: ByteArray): ByteArray {
        val payload = ByteArray(serverChallenge.size + tempBlob.size)
        System.arraycopy(serverChallenge, 0, payload, 0, serverChallenge.size)
        System.arraycopy(tempBlob, 0, payload, serverChallenge.size, tempBlob.size)
        return hmacMd5(responseKeyNt, payload)
    }

    fun randomBytes(count: Int): ByteArray = ByteArray(count).also { secureRandom.nextBytes(it) }

    fun windowsFileTime(epochMillis: Long = System.currentTimeMillis()): Long {
        return (epochMillis + 11_644_473_600_000L) * 10_000L
    }
}

// MARK: - NTLMSSP & SPNEGO Framing

data class NtlmChallenge(
    val serverChallenge: ByteArray,
    val flags: Long,
    val targetName: String,
    val targetInfo: ByteArray
)

object Ntlmssp {
    private val SIGNATURE = "NTLMSSP\u0000".toByteArray(Charsets.US_ASCII)
    private val NTLM_OID = byteArrayOf(0x06, 0x0A, 0x2B, 0x06, 0x01, 0x04, 0x01, 0x82.toByte(), 0x37, 0x02, 0x02, 0x0A)
    private val SPNEGO_OID = byteArrayOf(0x06, 0x06, 0x2B, 0x06, 0x01, 0x05, 0x05, 0x02)

    fun buildNegotiateMessage(): ByteArray {
        val out = ByteArrayOutputStream(32)
        out.write(SIGNATURE)
        Smb2Binary.writeUInt32LE(out, 0x0000_0001L) // Type 1 Negotiate
        val flags = 0x0000_0001L or
            0x0000_0004L or
            0x0000_0200L or
            0x0008_0000L or
            0x0080_0000L or
            0x2000_0000L or
            0x8000_0000L
        Smb2Binary.writeUInt32LE(out, flags)
        out.write(ByteArray(16))
        return out.toByteArray()
    }

    fun parseChallengeMessage(securityBuffer: ByteArray): NtlmChallenge? {
        val startIdx = indexOfSubarray(securityBuffer, SIGNATURE)
        if (startIdx < 0) return null
        val msg = securityBuffer.copyOfRange(startIdx, securityBuffer.size)
        if (msg.size < 32) return null
        if (Smb2Binary.readUInt32LE(msg, 8) != 2L) return null

        val targetNameLen = Smb2Binary.readUInt16LE(msg, 12)
        val targetNameOff = Smb2Binary.readUInt32LE(msg, 16).toInt()
        val flags = Smb2Binary.readUInt32LE(msg, 20)
        val serverChallenge = msg.copyOfRange(24, 32)

        val targetName = if (targetNameLen > 0 && targetNameOff >= 32 && targetNameOff + targetNameLen <= msg.size) {
            Smb2Binary.decodeUtf16LE(msg.copyOfRange(targetNameOff, targetNameOff + targetNameLen))
        } else ""

        val targetInfo = if (msg.size >= 48) {
            val tiLen = Smb2Binary.readUInt16LE(msg, 40)
            val tiOff = Smb2Binary.readUInt32LE(msg, 44).toInt()
            if (tiLen > 0 && tiOff >= 48 && tiOff + tiLen <= msg.size) {
                msg.copyOfRange(tiOff, tiOff + tiLen)
            } else ByteArray(0)
        } else ByteArray(0)

        return NtlmChallenge(serverChallenge, flags, targetName, targetInfo)
    }

    fun buildTempBlob(timestampFileTime: Long, clientChallenge: ByteArray, targetInfo: ByteArray): ByteArray {
        val out = ByteArrayOutputStream()
        out.write(0x01)
        out.write(0x01)
        Smb2Binary.writeUInt16LE(out, 0)
        Smb2Binary.writeUInt32LE(out, 0)
        Smb2Binary.writeUInt64LE(out, timestampFileTime)
        out.write(if (clientChallenge.size == 8) clientChallenge else ByteArray(8))
        Smb2Binary.writeUInt32LE(out, 0)
        if (targetInfo.isEmpty()) {
            Smb2Binary.writeUInt32LE(out, 0)
        } else {
            out.write(targetInfo)
        }
        Smb2Binary.writeUInt32LE(out, 0)
        return out.toByteArray()
    }

    fun buildAuthenticateMessage(
        challenge: NtlmChallenge,
        username: String,
        password: String,
        domain: String? = null,
        workstation: String = "XINRAN-ANDROID",
        clientChallenge: ByteArray? = null,
        timestampFileTime: Long? = null
    ): ByteArray {
        val trimmedUser = username.trim()
        val isAnonymous = trimmedUser.isEmpty() && password.isEmpty()

        val effectiveDomain: String
        val effectiveUser: String
        when {
            domain != null -> {
                effectiveDomain = domain
                effectiveUser = trimmedUser
            }
            trimmedUser.contains('\\') -> {
                effectiveDomain = trimmedUser.substringBefore('\\')
                effectiveUser = trimmedUser.substringAfter('\\')
            }
            else -> {
                effectiveDomain = challenge.targetName
                effectiveUser = trimmedUser
            }
        }

        val lmResponse: ByteArray
        val ntResponse: ByteArray
        val domainBytes: ByteArray
        val userBytes: ByteArray
        val workstationBytes: ByteArray

        if (isAnonymous) {
            lmResponse = byteArrayOf(0x00)
            ntResponse = ByteArray(0)
            domainBytes = ByteArray(0)
            userBytes = ByteArray(0)
            workstationBytes = ByteArray(0)
        } else {
            val cc = if (clientChallenge != null && clientChallenge.size == 8) clientChallenge else Smb2Crypto.randomBytes(8)
            val ts = timestampFileTime ?: Smb2Crypto.windowsFileTime()
            val responseKeyNt = Smb2Crypto.ntlmv2Hash(effectiveUser, effectiveDomain, password)
            val tempBlob = buildTempBlob(ts, cc, challenge.targetInfo)
            val proof = Smb2Crypto.ntProofStr(responseKeyNt, challenge.serverChallenge, tempBlob)
            ntResponse = proof + tempBlob

            val lmInput = challenge.serverChallenge + cc
            lmResponse = Smb2Crypto.hmacMd5(responseKeyNt, lmInput) + cc
            domainBytes = Smb2Binary.utf16LE(effectiveDomain)
            userBytes = Smb2Binary.utf16LE(effectiveUser)
            workstationBytes = Smb2Binary.utf16LE(workstation)
        }

        var cursor = 64
        fun alloc(payload: ByteArray): Pair<Int, Long> {
            val off = cursor.toLong()
            cursor += payload.size
            return payload.size to off
        }

        val domainField = alloc(domainBytes)
        val userField = alloc(userBytes)
        val wsField = alloc(workstationBytes)
        val lmField = alloc(lmResponse)
        val ntField = alloc(ntResponse)
        val sessionKeyOffset = cursor.toLong()

        val out = ByteArrayOutputStream(cursor)
        out.write(SIGNATURE)
        Smb2Binary.writeUInt32LE(out, 0x0000_0003L) // Type 3 Authenticate

        fun writeSecBuf(f: Pair<Int, Long>) {
            Smb2Binary.writeUInt16LE(out, f.first)
            Smb2Binary.writeUInt16LE(out, f.first)
            Smb2Binary.writeUInt32LE(out, f.second)
        }
        writeSecBuf(lmField)
        writeSecBuf(ntField)
        writeSecBuf(domainField)
        writeSecBuf(userField)
        writeSecBuf(wsField)
        writeSecBuf(0 to sessionKeyOffset)

        var flags = 0x0000_0001L or
            0x0000_0200L or
            0x0008_0000L or
            0x0080_0000L or
            0x2000_0000L or
            0x8000_0000L
        if (isAnonymous) flags = flags or 0x0000_0800L
        Smb2Binary.writeUInt32LE(out, flags)

        out.write(domainBytes)
        out.write(userBytes)
        out.write(workstationBytes)
        out.write(lmResponse)
        out.write(ntResponse)
        return out.toByteArray()
    }

    fun wrapSpnegoNegotiate(ntlmToken: ByteArray): ByteArray {
        val mechTypes = derTag(0xA0, derTag(0x30, NTLM_OID))
        val mechToken = derTag(0xA2, derTag(0x04, ntlmToken))
        val negTokenInit = derTag(0xA0, derTag(0x30, mechTypes + mechToken))
        return derTag(0x60, SPNEGO_OID + negTokenInit)
    }

    fun wrapSpnegoAuthenticate(ntlmToken: ByteArray): ByteArray {
        val responseToken = derTag(0xA2, derTag(0x04, ntlmToken))
        return derTag(0xA1, derTag(0x30, responseToken))
    }

    private fun derTag(tag: Int, content: ByteArray): ByteArray {
        val out = ByteArrayOutputStream(content.size + 4)
        out.write(tag)
        val len = content.size
        when {
            len < 0x80 -> out.write(len)
            len <= 0xFF -> {
                out.write(0x81)
                out.write(len)
            }
            else -> {
                out.write(0x82)
                out.write((len ushr 8) and 0xFF)
                out.write(len and 0xFF)
            }
        }
        out.write(content)
        return out.toByteArray()
    }

    private fun indexOfSubarray(haystack: ByteArray, needle: ByteArray): Int {
        outer@ for (i in 0..(haystack.size - needle.size)) {
            for (j in needle.indices) {
                if (haystack[i + j] != needle[j]) continue@outer
            }
            return i
        }
        return -1
    }
}

// MARK: - SMB2 Header & Directory Parser

object Smb2Command {
    const val NEGOTIATE = 0x0000
    const val SESSION_SETUP = 0x0001
    const val LOGOFF = 0x0002
    const val TREE_CONNECT = 0x0003
    const val TREE_DISCONNECT = 0x0004
    const val CREATE = 0x0005
    const val CLOSE = 0x0006
    const val READ = 0x0008
    const val QUERY_DIRECTORY = 0x000E
}

object Smb2Status {
    const val SUCCESS = 0x0000_0000L
    const val MORE_PROCESSING_REQUIRED = 0xC000_0016L
    const val NO_MORE_FILES = 0x8000_0006L
    const val END_OF_FILE = 0xC000_0011L
    const val ACCESS_DENIED = 0xC000_0022L
    const val LOGON_FAILURE = 0xC000_006DL
    const val BAD_NETWORK_NAME = 0xC000_00CCL
}

data class Smb2Header(
    val creditCharge: Int = 1,
    val status: Long = 0,
    val command: Int,
    val credits: Int = 32,
    val flags: Long = 0,
    val nextCommand: Long = 0,
    val messageId: Long = 0,
    val processId: Long = 0,
    val treeId: Long = 0,
    val sessionId: Long = 0,
    val signature: ByteArray = ByteArray(16)
) {
    fun encode(): ByteArray {
        val out = ByteArrayOutputStream(SIZE)
        out.write(PROTOCOL_SIGNATURE)
        Smb2Binary.writeUInt16LE(out, SIZE)
        Smb2Binary.writeUInt16LE(out, creditCharge)
        Smb2Binary.writeUInt32LE(out, status)
        Smb2Binary.writeUInt16LE(out, command)
        Smb2Binary.writeUInt16LE(out, credits)
        Smb2Binary.writeUInt32LE(out, flags)
        Smb2Binary.writeUInt32LE(out, nextCommand)
        Smb2Binary.writeUInt64LE(out, messageId)
        Smb2Binary.writeUInt32LE(out, processId)
        Smb2Binary.writeUInt32LE(out, treeId)
        Smb2Binary.writeUInt64LE(out, sessionId)
        val sig = if (signature.size == 16) signature else ByteArray(16)
        out.write(sig)
        return out.toByteArray()
    }

    companion object {
        val PROTOCOL_SIGNATURE = byteArrayOf(0xFE.toByte(), 0x53, 0x4D, 0x42)
        val TRANSFORM_SIGNATURE = byteArrayOf(0xFD.toByte(), 0x53, 0x4D, 0x42)
        const val SIZE = 64

        fun decode(data: ByteArray): Smb2Header {
            if (data.size < 4) throw Smb2Exception.MalformedPacket("响应包长度不足 4 字节")
            val magic = data.copyOfRange(0, 4)
            if (magic.contentEquals(TRANSFORM_SIGNATURE)) throw Smb2Exception.EncryptionRequired()
            if (!magic.contentEquals(PROTOCOL_SIGNATURE)) throw Smb2Exception.MalformedPacket("非 SMB2 协议魔数")
            if (data.size < SIZE) throw Smb2Exception.MalformedPacket("SMB2 头部不足 64 字节")
            val structSize = Smb2Binary.readUInt16LE(data, 4)
            if (structSize != SIZE) throw Smb2Exception.MalformedPacket("SMB2 StructureSize 异常：$structSize")

            return Smb2Header(
                creditCharge = Smb2Binary.readUInt16LE(data, 6),
                status = Smb2Binary.readUInt32LE(data, 8),
                command = Smb2Binary.readUInt16LE(data, 12),
                credits = Smb2Binary.readUInt16LE(data, 14),
                flags = Smb2Binary.readUInt32LE(data, 16),
                nextCommand = Smb2Binary.readUInt32LE(data, 20),
                messageId = Smb2Binary.readInt64LE(data, 24),
                processId = Smb2Binary.readUInt32LE(data, 32),
                treeId = Smb2Binary.readUInt32LE(data, 36),
                sessionId = Smb2Binary.readInt64LE(data, 40),
                signature = data.copyOfRange(48, 64)
            )
        }

        fun wrapNetBiosFrame(smbPacket: ByteArray): ByteArray {
            val len = smbPacket.size
            val out = ByteArray(4 + len)
            out[0] = 0x00
            out[1] = ((len ushr 16) and 0xFF).toByte()
            out[2] = ((len ushr 8) and 0xFF).toByte()
            out[3] = (len and 0xFF).toByte()
            System.arraycopy(smbPacket, 0, out, 4, len)
            return out
        }
    }
}

object Smb2DirectoryParser {
    fun parseFileIdBothDirectoryInfo(data: ByteArray): List<Smb2DirectoryEntry> {
        val entries = mutableListOf<Smb2DirectoryEntry>()
        var offset = 0
        var guard = 0
        while (offset + 104 <= data.size && guard < 100_000) {
            guard++
            val nextEntryOffset = Smb2Binary.readUInt32LE(data, offset).toInt()
            val endOfFile = Smb2Binary.readInt64LE(data, offset + 40)
            val fileAttributes = Smb2Binary.readUInt32LE(data, offset + 56)
            val fileNameLength = Smb2Binary.readUInt32LE(data, offset + 60).toInt()

            val nameStart = offset + 104
            val nameEnd = nameStart + fileNameLength
            if (fileNameLength > 0 && nameEnd <= data.size) {
                val name = Smb2Binary.decodeUtf16LE(data.copyOfRange(nameStart, nameEnd))
                if (name.isNotEmpty() && name != "." && name != "..") {
                    entries.add(Smb2DirectoryEntry(name, endOfFile.coerceAtLeast(0L), fileAttributes))
                }
            }
            if (nextEntryOffset == 0) break
            val next = offset + nextEntryOffset
            if (next <= offset || next >= data.size) break
            offset = next
        }
        return entries
    }
}

// MARK: - Pure-Kotlin SMB2/3 Client

class SmbLanClient(
    val endpoint: Smb2Endpoint,
    private val username: String = "",
    private val password: String = "",
    private val timeoutMs: Int = 15_000
) {
    private val ioMutex = Mutex()
    private var socket: Socket? = null
    private var input: DataInputStream? = null
    private var output: OutputStream? = null
    private var nextMessageId: Long = 0L
    private var sessionId: Long = 0L
    private var treeId: Long = 0L
    private var dialectRevision: Int = 0
    private var serverCapabilities: Long = 0L
    private var maxReadSize: Int = 65_536
    private var maxTransactSize: Int = 65_536
    private var connected: Boolean = false

    suspend fun connect() = ioMutex.withLock {
        withContext(Dispatchers.IO) {
            if (connected) return@withContext
            disconnectLocked()
            val sock = Socket()
            try {
                sock.connect(InetSocketAddress(endpoint.host, endpoint.port), timeoutMs)
                sock.soTimeout = timeoutMs
                sock.tcpNoDelay = true
                socket = sock
                input = DataInputStream(BufferedInputStream(sock.getInputStream()))
                output = sock.getOutputStream()
                nextMessageId = 0L
                sessionId = 0L
                treeId = 0L

                negotiateLocked()
                sessionSetupLocked()
                treeConnectLocked()
                connected = true
            } catch (err: Smb2Exception) {
                disconnectLocked()
                throw err
            } catch (err: java.net.SocketTimeoutException) {
                disconnectLocked()
                throw Smb2Exception.Timeout()
            } catch (err: Exception) {
                disconnectLocked()
                throw Smb2Exception.ConnectionFailed(err.message ?: err.javaClass.simpleName)
            }
        }
    }

    suspend fun disconnect() = ioMutex.withLock {
        withContext(Dispatchers.IO) { disconnectLocked() }
    }

    suspend fun listDirectory(relativePath: String = endpoint.baseSubpath): List<Smb2DirectoryEntry> =
        ioMutex.withLock {
            withContext(Dispatchers.IO) {
                ensureConnectedLocked()
                val smbPath = normalizeSmbRelativePath(relativePath, endpoint.baseSubpath)
                val dirFile = createLocked(smbPath, isDirectory = true)
                try {
                    val all = mutableListOf<Smb2DirectoryEntry>()
                    var isFirst = true
                    var pages = 0
                    while (pages < 256) {
                        pages++
                        val (chunk, hasMore) = queryDirectoryPageLocked(dirFile.fileId, restart = isFirst)
                        all.addAll(chunk)
                        isFirst = false
                        if (!hasMore) break
                    }
                    all
                } finally {
                    runCatching { closeFileLocked(dirFile.fileId) }
                }
            }
        }

    suspend fun openFile(relativePath: String): Smb2OpenFile = ioMutex.withLock {
        withContext(Dispatchers.IO) {
            ensureConnectedLocked()
            val smbPath = normalizeSmbRelativePath(relativePath, endpoint.baseSubpath)
            if (smbPath.isEmpty()) throw Smb2Exception.InvalidPath()
            createLocked(smbPath, isDirectory = false)
        }
    }

    suspend fun readChunk(fileId: Smb2FileId, offset: Long, length: Int): ByteArray = ioMutex.withLock {
        withContext(Dispatchers.IO) {
            ensureConnectedLocked()
            readChunkLocked(fileId, offset, length)
        }
    }

    suspend fun readFileRange(relativePath: String, offset: Long, length: Int): ByteArray = ioMutex.withLock {
        withContext(Dispatchers.IO) {
            ensureConnectedLocked()
            val smbPath = normalizeSmbRelativePath(relativePath, endpoint.baseSubpath)
            if (smbPath.isEmpty()) throw Smb2Exception.InvalidPath()
            val opened = createLocked(smbPath, isDirectory = false)
            try {
                val out = ByteArrayOutputStream(length.coerceAtMost(262_144))
                var cursor = offset
                var remaining = length
                while (remaining > 0) {
                    val chunk = readChunkLocked(opened.fileId, cursor, remaining)
                    if (chunk.isEmpty()) break
                    out.write(chunk)
                    cursor += chunk.size
                    remaining -= chunk.size
                }
                out.toByteArray()
            } finally {
                runCatching { closeFileLocked(opened.fileId) }
            }
        }
    }

    suspend fun closeFile(fileId: Smb2FileId) = ioMutex.withLock {
        withContext(Dispatchers.IO) {
            runCatching { closeFileLocked(fileId) }
        }
    }

    private fun ensureConnectedLocked() {
        if (!connected || socket == null || socket?.isClosed == true) {
            throw Smb2Exception.NotConnected()
        }
    }

    private fun disconnectLocked() {
        runCatching { socket?.close() }
        socket = null
        input = null
        output = null
        connected = false
        sessionId = 0L
        treeId = 0L
    }

    private fun negotiateLocked() {
        val dialects = intArrayOf(0x0202, 0x0210, 0x0300, 0x0302)
        val body = ByteArrayOutputStream(36 + dialects.size * 2)
        Smb2Binary.writeUInt16LE(body, 36)
        Smb2Binary.writeUInt16LE(body, dialects.size)
        Smb2Binary.writeUInt16LE(body, 0x0001)
        Smb2Binary.writeUInt16LE(body, 0)
        Smb2Binary.writeUInt32LE(body, 0)
        body.write(Smb2Crypto.randomBytes(16))
        Smb2Binary.writeUInt64LE(body, 0L)
        for (d in dialects) Smb2Binary.writeUInt16LE(body, d)

        val (header, packet) = exchangeLocked(Smb2Command.NEGOTIATE, body.toByteArray(), creditCharge = 0)
        checkStatus(header.status, "NEGOTIATE")
        if (packet.size < Smb2Header.SIZE + 40) throw Smb2Exception.MalformedPacket("NEGOTIATE 响应长度不足")
        val dialect = Smb2Binary.readUInt16LE(packet, Smb2Header.SIZE + 4)
        if (dialect !in dialects) throw Smb2Exception.UnsupportedDialect(dialect)

        dialectRevision = dialect
        serverCapabilities = Smb2Binary.readUInt32LE(packet, Smb2Header.SIZE + 24)
        maxTransactSize = Smb2Binary.readUInt32LE(packet, Smb2Header.SIZE + 28).toInt().coerceIn(16_384, 1_048_576)
        maxReadSize = Smb2Binary.readUInt32LE(packet, Smb2Header.SIZE + 32).toInt().coerceIn(16_384, 1_048_576)
    }

    private fun sessionSetupLocked() {
        val type1 = Ntlmssp.wrapSpnegoNegotiate(Ntlmssp.buildNegotiateMessage())
        val (hdr1, pkt1) = sendSessionSetupLocked(type1)
        if (hdr1.status == Smb2Status.LOGON_FAILURE) {
            throw Smb2Exception.AuthenticationFailed("用户名或密码错误")
        }
        if (hdr1.status != Smb2Status.MORE_PROCESSING_REQUIRED) {
            checkStatus(hdr1.status, "SESSION_SETUP(1)")
            sessionId = hdr1.sessionId
            verifySessionNotEncrypted(pkt1)
            return
        }

        sessionId = hdr1.sessionId
        val secBuf = extractSessionSecurityBuffer(pkt1)
        val challenge = Ntlmssp.parseChallengeMessage(secBuf)
            ?: throw Smb2Exception.AuthenticationFailed("服务器未返回有效的 NTLM Challenge")

        val type3Raw = Ntlmssp.buildAuthenticateMessage(challenge, username, password)
        val type3 = Ntlmssp.wrapSpnegoAuthenticate(type3Raw)
        val (hdr2, pkt2) = sendSessionSetupLocked(type3)
        if (hdr2.status == Smb2Status.LOGON_FAILURE) {
            throw Smb2Exception.AuthenticationFailed("用户名或密码被拒绝")
        }
        if (hdr2.status == Smb2Status.ACCESS_DENIED && (serverCapabilities and GLOBAL_CAP_ENCRYPTION) != 0L) {
            throw Smb2Exception.EncryptionRequired()
        }
        checkStatus(hdr2.status, "SESSION_SETUP(2)")
        sessionId = hdr2.sessionId
        verifySessionNotEncrypted(pkt2)
    }

    private fun sendSessionSetupLocked(securityBuffer: ByteArray): Pair<Smb2Header, ByteArray> {
        val body = ByteArrayOutputStream(24 + securityBuffer.size)
        Smb2Binary.writeUInt16LE(body, 25)
        body.write(0x00)
        body.write(0x01)
        Smb2Binary.writeUInt32LE(body, 0)
        Smb2Binary.writeUInt32LE(body, 0)
        Smb2Binary.writeUInt16LE(body, Smb2Header.SIZE + 24)
        Smb2Binary.writeUInt16LE(body, securityBuffer.size)
        Smb2Binary.writeUInt64LE(body, 0L)
        body.write(securityBuffer)
        return exchangeLocked(Smb2Command.SESSION_SETUP, body.toByteArray())
    }

    private fun extractSessionSecurityBuffer(packet: ByteArray): ByteArray {
        if (packet.size < Smb2Header.SIZE + 8) throw Smb2Exception.MalformedPacket("SESSION_SETUP 响应长度不足")
        val offset = Smb2Binary.readUInt16LE(packet, Smb2Header.SIZE + 4)
        val length = Smb2Binary.readUInt16LE(packet, Smb2Header.SIZE + 6)
        if (offset < Smb2Header.SIZE || offset + length > packet.size) {
            throw Smb2Exception.MalformedPacket("SESSION_SETUP SecurityBuffer 越界")
        }
        return packet.copyOfRange(offset, offset + length)
    }

    private fun verifySessionNotEncrypted(packet: ByteArray) {
        if (packet.size >= Smb2Header.SIZE + 4) {
            val sessionFlags = Smb2Binary.readUInt16LE(packet, Smb2Header.SIZE + 2)
            if ((sessionFlags and SESSION_FLAG_ENCRYPT_DATA) != 0) {
                throw Smb2Exception.EncryptionRequired()
            }
        }
    }

    private fun treeConnectLocked() {
        val pathData = Smb2Binary.utf16LE(endpoint.treeConnectUnc)
        val body = ByteArrayOutputStream(8 + pathData.size)
        Smb2Binary.writeUInt16LE(body, 9)
        Smb2Binary.writeUInt16LE(body, 0)
        Smb2Binary.writeUInt16LE(body, Smb2Header.SIZE + 8)
        Smb2Binary.writeUInt16LE(body, pathData.size)
        body.write(pathData)

        val (header, packet) = exchangeLocked(Smb2Command.TREE_CONNECT, body.toByteArray())
        if (header.status == Smb2Status.ACCESS_DENIED && (serverCapabilities and GLOBAL_CAP_ENCRYPTION) != 0L) {
            throw Smb2Exception.EncryptionRequired()
        }
        if (header.status == Smb2Status.BAD_NETWORK_NAME) {
            throw Smb2Exception.InvalidEndpoint("共享名称「${endpoint.share}」不存在")
        }
        checkStatus(header.status, "TREE_CONNECT")
        treeId = header.treeId
        if (packet.size >= Smb2Header.SIZE + 8) {
            val shareFlags = Smb2Binary.readUInt32LE(packet, Smb2Header.SIZE + 4)
            if ((shareFlags and SHARE_FLAG_ENCRYPT_DATA) != 0L) {
                throw Smb2Exception.EncryptionRequired()
            }
        }
    }

    private fun createLocked(path: String, isDirectory: Boolean): Smb2OpenFile {
        val nameData = Smb2Binary.utf16LE(path)
        val body = ByteArrayOutputStream(56 + maxOf(1, nameData.size))
        Smb2Binary.writeUInt16LE(body, 57)
        body.write(0x00)
        body.write(0x00)
        Smb2Binary.writeUInt32LE(body, 0x0000_0002L)
        Smb2Binary.writeUInt64LE(body, 0L)
        Smb2Binary.writeUInt64LE(body, 0L)
        Smb2Binary.writeUInt32LE(body, if (isDirectory) 0x0010_0081L else 0x0012_0089L)
        Smb2Binary.writeUInt32LE(body, 0L)
        Smb2Binary.writeUInt32LE(body, 0x0000_0007L)
        Smb2Binary.writeUInt32LE(body, 0x0000_0001L)
        Smb2Binary.writeUInt32LE(body, if (isDirectory) 0x0000_0001L else 0x0000_0040L)
        Smb2Binary.writeUInt16LE(body, Smb2Header.SIZE + 56)
        Smb2Binary.writeUInt16LE(body, nameData.size)
        Smb2Binary.writeUInt32LE(body, 0L)
        Smb2Binary.writeUInt32LE(body, 0L)
        if (nameData.isEmpty()) body.write(0x00) else body.write(nameData)

        val (header, packet) = exchangeLocked(Smb2Command.CREATE, body.toByteArray())
        checkStatus(header.status, "CREATE(${path.ifEmpty { "/" }})")
        if (packet.size < Smb2Header.SIZE + 80) throw Smb2Exception.MalformedPacket("CREATE 响应长度不足")
        val endOfFile = Smb2Binary.readInt64LE(packet, Smb2Header.SIZE + 48)
        val attrs = Smb2Binary.readUInt32LE(packet, Smb2Header.SIZE + 56)
        val fileId = Smb2FileId.fromBytes(packet, Smb2Header.SIZE + 64)
            ?: throw Smb2Exception.MalformedPacket("无法解析 CREATE FileId")
        return Smb2OpenFile(fileId, endOfFile.coerceAtLeast(0L), attrs)
    }

    private fun queryDirectoryPageLocked(fileId: Smb2FileId, restart: Boolean): Pair<List<Smb2DirectoryEntry>, Boolean> {
        val pattern = Smb2Binary.utf16LE("*")
        val outBufLen = minOf(maxTransactSize, 65_536)
        val body = ByteArrayOutputStream(32 + pattern.size)
        Smb2Binary.writeUInt16LE(body, 33)
        body.write(0x25) // FileIdBothDirectoryInformation
        body.write(if (restart) 0x01 else 0x00)
        Smb2Binary.writeUInt32LE(body, 0L)
        body.write(fileId.toBytes())
        Smb2Binary.writeUInt16LE(body, Smb2Header.SIZE + 32)
        Smb2Binary.writeUInt16LE(body, pattern.size)
        Smb2Binary.writeUInt32LE(body, outBufLen.toLong())
        body.write(pattern)

        val (header, packet) = exchangeLocked(Smb2Command.QUERY_DIRECTORY, body.toByteArray())
        if (header.status == Smb2Status.NO_MORE_FILES) return emptyList<Smb2DirectoryEntry>() to false
        checkStatus(header.status, "QUERY_DIRECTORY")
        if (packet.size < Smb2Header.SIZE + 8) throw Smb2Exception.MalformedPacket("QUERY_DIRECTORY 响应长度不足")
        val bufOffset = Smb2Binary.readUInt16LE(packet, Smb2Header.SIZE + 2)
        val bufLength = Smb2Binary.readUInt32LE(packet, Smb2Header.SIZE + 4).toInt()
        if (bufOffset < Smb2Header.SIZE || bufOffset + bufLength > packet.size) {
            throw Smb2Exception.MalformedPacket("QUERY_DIRECTORY 缓冲区越界")
        }
        val slice = packet.copyOfRange(bufOffset, bufOffset + bufLength)
        return Smb2DirectoryParser.parseFileIdBothDirectoryInfo(slice) to slice.isNotEmpty()
    }

    private fun readChunkLocked(fileId: Smb2FileId, offset: Long, length: Int): ByteArray {
        val clampedLen = length.coerceIn(1, minOf(maxReadSize, 262_144))
        val creditCharge = if (dialectRevision >= 0x0210) ((clampedLen - 1) / 65_536 + 1).coerceAtLeast(1) else 1

        val body = ByteArrayOutputStream(49)
        Smb2Binary.writeUInt16LE(body, 49)
        body.write(0x50)
        body.write(0x00)
        Smb2Binary.writeUInt32LE(body, clampedLen.toLong())
        Smb2Binary.writeUInt64LE(body, offset)
        body.write(fileId.toBytes())
        Smb2Binary.writeUInt32LE(body, 0L)
        Smb2Binary.writeUInt32LE(body, 0L)
        Smb2Binary.writeUInt32LE(body, 0L)
        Smb2Binary.writeUInt16LE(body, 0)
        Smb2Binary.writeUInt16LE(body, 0)
        body.write(0x00)

        val (header, packet) = exchangeLocked(Smb2Command.READ, body.toByteArray(), creditCharge)
        if (header.status == Smb2Status.END_OF_FILE) return ByteArray(0)
        checkStatus(header.status, "READ")
        if (packet.size < Smb2Header.SIZE + 16) throw Smb2Exception.MalformedPacket("READ 响应体长度不足")
        val dataOffset = packet[Smb2Header.SIZE + 2].toInt() and 0xFF
        val dataLength = Smb2Binary.readUInt32LE(packet, Smb2Header.SIZE + 4).toInt()
        if (dataLength < 0 || dataOffset < Smb2Header.SIZE || dataOffset + dataLength > packet.size) {
            throw Smb2Exception.MalformedPacket("READ 响应数据偏移越界")
        }
        return packet.copyOfRange(dataOffset, dataOffset + dataLength)
    }

    private fun closeFileLocked(fileId: Smb2FileId) {
        if (!connected) return
        val body = ByteArrayOutputStream(24)
        Smb2Binary.writeUInt16LE(body, 24)
        Smb2Binary.writeUInt16LE(body, 0)
        Smb2Binary.writeUInt32LE(body, 0L)
        body.write(fileId.toBytes())
        exchangeLocked(Smb2Command.CLOSE, body.toByteArray())
    }

    private fun exchangeLocked(command: Int, body: ByteArray, creditCharge: Int = 1): Pair<Smb2Header, ByteArray> {
        val out = output ?: throw Smb2Exception.NotConnected()
        val inp = input ?: throw Smb2Exception.NotConnected()
        val msgId = nextMessageId
        nextMessageId += creditCharge.coerceAtLeast(1).toLong()

        val header = Smb2Header(
            creditCharge = creditCharge,
            command = command,
            credits = 32,
            messageId = msgId,
            treeId = treeId,
            sessionId = sessionId
        )
        val packet = header.encode() + body
        out.write(Smb2Header.wrapNetBiosFrame(packet))
        out.flush()

        val nbHeader = ByteArray(4)
        inp.readFully(nbHeader)
        val frameLen = ((nbHeader[1].toInt() and 0xFF) shl 16) or
            ((nbHeader[2].toInt() and 0xFF) shl 8) or
            (nbHeader[3].toInt() and 0xFF)
        if (frameLen < 4 || frameLen > 16 * 1024 * 1024) {
            throw Smb2Exception.MalformedPacket("NetBIOS 帧长度非法：$frameLen")
        }
        val respPacket = ByteArray(frameLen)
        inp.readFully(respPacket)
        return Smb2Header.decode(respPacket) to respPacket
    }

    private fun checkStatus(status: Long, context: String) {
        if (status == Smb2Status.SUCCESS) return
        if (status == Smb2Status.ACCESS_DENIED && (serverCapabilities and GLOBAL_CAP_ENCRYPTION) != 0L) {
            throw Smb2Exception.EncryptionRequired()
        }
        throw Smb2Exception.NtStatus(status, context)
    }

    companion object {
        const val GLOBAL_CAP_ENCRYPTION = 0x0000_0040L
        const val SESSION_FLAG_ENCRYPT_DATA = 0x0004
        const val SHARE_FLAG_ENCRYPT_DATA = 0x0000_0080L

        fun normalizeSmbRelativePath(raw: String, baseSubpath: String = ""): String {
            if (raw.contains('\u0000') || baseSubpath.contains('\u0000')) {
                throw Smb2Exception.InvalidPath()
            }
            val rawParts = raw.replace('\\', '/').trim().split('/').filter { it.isNotEmpty() }
            if (rawParts.any { it == "." || it == ".." }) {
                throw Smb2Exception.InvalidPath()
            }
            val baseParts = baseSubpath.replace('\\', '/').trim().split('/').filter { it.isNotEmpty() }
            if (baseParts.any { it == "." || it == ".." }) {
                throw Smb2Exception.InvalidPath()
            }
            if (baseParts.isEmpty()) {
                return rawParts.joinToString("\\")
            }
            if (rawParts.isEmpty()) {
                return baseParts.joinToString("\\")
            }
            if (rawParts.size < baseParts.size || rawParts.subList(0, baseParts.size) != baseParts) {
                throw Smb2Exception.InvalidPath()
            }
            return rawParts.joinToString("\\")
        }
    }
}

// MARK: - Local Loopback HTTP Range Streaming Proxy for ExoPlayer

@Serializable
data class SmbShareConfig(
    val id: String = UUID.randomUUID().toString(),
    val name: String,
    val smbUrl: String,
    val username: String = "",
    val password: String = "",
    val basePath: String = "/"
)

/**
 * Local `127.0.0.1` loopback HTTP/1.1 Range streaming proxy that exposes SMB2 files to ExoPlayer.
 * Supports `HEAD`, `GET`, `Range: bytes=start-end` (`206 Partial Content`), and per-session token auth.
 */
class SmbLocalStreamProxy {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val sessionToken = UUID.randomUUID().toString().replace("-", "")
    private val configs = ConcurrentHashMap<String, SmbShareConfig>()
    private var serverSocket: ServerSocket? = null
    private var acceptJob: Job? = null

    val boundPort: Int? get() = serverSocket?.localPort?.takeIf { it > 0 }
    val isRunning: Boolean get() = serverSocket?.isClosed == false

    fun registerShare(config: SmbShareConfig) {
        configs[config.id] = config
    }

    fun start(): Int {
        boundPort?.let { if (isRunning) return it }
        val ss = ServerSocket(0, 16, InetAddress.getByName("127.0.0.1"))
        serverSocket = ss
        acceptJob = scope.launch {
            while (isActive && !ss.isClosed) {
                val client = runCatching { ss.accept() }.getOrNull() ?: break
                launch { handleHttpClient(client) }
            }
        }
        return ss.localPort
    }

    fun stop() {
        acceptJob?.cancel()
        acceptJob = null
        runCatching { serverSocket?.close() }
        serverSocket = null
    }

    fun buildStreamUrl(shareId: String, relativePath: String): String {
        val port = start()
        val encodedShare = URLEncoder.encode(shareId, "UTF-8")
        val encodedPath = URLEncoder.encode(relativePath, "UTF-8")
        return "http://127.0.0.1:$port/smb/stream?token=$sessionToken&share=$encodedShare&path=$encodedPath"
    }

    /**
     * Resolves a tokenless logical SMB track ID (`smb://<shareId>/<relPath>`) into a
     * freshly minted per-session loopback streaming URL for playback.
     */
    fun resolvePlaybackUrl(trackId: String): String? {
        if (!trackId.startsWith(LOGICAL_ID_PREFIX)) return null
        val remainder = trackId.removePrefix(LOGICAL_ID_PREFIX)
        val slash = remainder.indexOf('/')
        if (slash <= 0 || slash >= remainder.lastIndex) return null
        val shareId = remainder.substring(0, slash)
        val relPath = remainder.substring(slash + 1)
        val shareConfig = configs[shareId] ?: return null
        val endpoint = runCatching { Smb2Endpoint.parse(shareConfig.smbUrl, shareConfig.basePath) }.getOrNull()
            ?: return null
        val normalized = runCatching {
            SmbLanClient.normalizeSmbRelativePath(relPath, endpoint.baseSubpath)
        }.getOrNull()?.takeIf { it.isNotEmpty() } ?: return null
        return buildStreamUrl(shareId, normalized.replace('\\', '/'))
    }

    fun makeTrack(config: SmbShareConfig, relativePath: String, entry: Smb2DirectoryEntry): Track? {
        val ext = entry.name.substringAfterLast('.', "").lowercase()
        if (ext !in OpenListProvider.SUPPORTED_AUDIO_EXTENSIONS) return null
        val endpoint = runCatching { Smb2Endpoint.parse(config.smbUrl, config.basePath) }.getOrNull() ?: return null
        val normalized = runCatching {
            SmbLanClient.normalizeSmbRelativePath(relativePath, endpoint.baseSubpath)
        }.getOrNull()?.takeIf { it.isNotEmpty() } ?: return null
        val cleanRel = normalized.replace('\\', '/')
        registerShare(config)
        val logicalId = buildLogicalTrackId(config.id, cleanRel)
        val parent = cleanRel.substringBeforeLast('/', "").substringAfterLast('/').ifBlank { config.name }
        return Track(
            id = logicalId,
            sourceId = config.id,
            platformCode = "smb",
            title = entry.name.substringBeforeLast('.', entry.name),
            artist = parent,
            album = parent.takeUnless { it == config.name }
        )
    }

    private suspend fun handleHttpClient(socket: Socket) {
        socket.use { client ->
            client.soTimeout = 20_000
            val input = BufferedInputStream(client.getInputStream())
            val output = client.getOutputStream()

            val headerText = readHttpHeaders(input) ?: return
            val lines = headerText.split("\r\n")
            val reqLine = lines.firstOrNull()?.split(" ") ?: return
            if (reqLine.size < 2) return
            val method = reqLine[0].uppercase()
            val rawTarget = reqLine[1]
            if (method != "GET" && method != "HEAD") {
                writeSimpleResponse(output, 405, "Method Not Allowed", "Only GET/HEAD supported")
                return
            }

            val query = parseQueryParams(rawTarget.substringAfter('?', ""))
            val candidateToken = query["token"].orEmpty().toByteArray(Charsets.UTF_8)
            val expectedToken = sessionToken.toByteArray(Charsets.UTF_8)
            if (!java.security.MessageDigest.isEqual(candidateToken, expectedToken)) {
                writeSimpleResponse(output, 403, "Forbidden", "Invalid token")
                return
            }
            val shareId = query["share"]
            val relPath = query["path"]
            val shareConfig = shareId?.let { configs[it] }
            if (shareConfig == null || relPath.isNullOrBlank()) {
                writeSimpleResponse(output, 404, "Not Found", "Share or file not found")
                return
            }

            val headers = mutableMapOf<String, String>()
            for (line in lines.drop(1)) {
                val idx = line.indexOf(':')
                if (idx > 0) headers[line.substring(0, idx).trim().lowercase()] = line.substring(idx + 1).trim()
            }

            val endpoint = runCatching { Smb2Endpoint.parse(shareConfig.smbUrl, shareConfig.basePath) }.getOrNull()
            if (endpoint == null) {
                writeSimpleResponse(output, 400, "Bad Request", "Invalid SMB endpoint")
                return
            }
            val safePath = runCatching {
                SmbLanClient.normalizeSmbRelativePath(relPath, endpoint.baseSubpath)
            }.getOrNull()?.takeIf { it.isNotEmpty() }
            if (safePath == null) {
                writeSimpleResponse(output, 403, "Forbidden", "Invalid SMB path")
                return
            }

            val smbClient = SmbLanClient(
                endpoint = endpoint,
                username = shareConfig.username,
                password = shareConfig.password
            )
            var headersSent = false
            try {
                smbClient.connect()
                val opened = smbClient.openFile(safePath)
                try {
                    val totalSize = opened.fileSize
                    val range = parseByteRange(headers["range"], totalSize)
                    val mime = guessAudioMime(safePath)

                    if (range == null) {
                        val head = "HTTP/1.1 200 OK\r\n" +
                            "Content-Type: $mime\r\n" +
                            "Accept-Ranges: bytes\r\n" +
                            "Content-Length: $totalSize\r\n" +
                            "Connection: close\r\n\r\n"
                        headersSent = true
                        output.write(head.toByteArray(Charsets.ISO_8859_1))
                        if (method == "GET") {
                            streamSmbRange(smbClient, opened.fileId, 0L, totalSize, output)
                        }
                    } else {
                        val (start, end) = range
                        val contentLen = (end - start + 1L).coerceAtLeast(0L)
                        val head = "HTTP/1.1 206 Partial Content\r\n" +
                            "Content-Type: $mime\r\n" +
                            "Accept-Ranges: bytes\r\n" +
                            "Content-Range: bytes $start-$end/$totalSize\r\n" +
                            "Content-Length: $contentLen\r\n" +
                            "Connection: close\r\n\r\n"
                        headersSent = true
                        output.write(head.toByteArray(Charsets.ISO_8859_1))
                        if (method == "GET") {
                            streamSmbRange(smbClient, opened.fileId, start, contentLen, output)
                        }
                    }
                    output.flush()
                } finally {
                    smbClient.closeFile(opened.fileId)
                }
            } catch (err: Exception) {
                if (!headersSent) {
                    runCatching { writeSimpleResponse(output, 502, "Bad Gateway", LogRedactor.redact(err.message ?: "SMB error")) }
                }
            } finally {
                smbClient.disconnect()
            }
        }
    }

    private suspend fun streamSmbRange(
        client: SmbLanClient,
        fileId: Smb2FileId,
        startOffset: Long,
        length: Long,
        out: OutputStream
    ) {
        var cursor = startOffset
        var remaining = length
        while (remaining > 0L) {
            val reqLen = minOf(remaining, 131_072L).toInt()
            val chunk = client.readChunk(fileId, cursor, reqLen)
            if (chunk.isEmpty()) break
            out.write(chunk)
            cursor += chunk.size
            remaining -= chunk.size
        }
    }

    private fun readHttpHeaders(input: BufferedInputStream): String? {
        val out = ByteArrayOutputStream()
        var matched = 0
        while (out.size() < 16 * 1024) {
            val b = input.read()
            if (b == -1) return null
            out.write(b)
            matched = when {
                matched == 0 && b == '\r'.code -> 1
                matched == 1 && b == '\n'.code -> 2
                matched == 2 && b == '\r'.code -> 3
                matched == 3 && b == '\n'.code -> 4
                else -> 0
            }
            if (matched == 4) return out.toString(Charsets.ISO_8859_1.name())
        }
        return null
    }

    private fun writeSimpleResponse(out: OutputStream, status: Int, reason: String, body: String) {
        val bytes = body.toByteArray(Charsets.UTF_8)
        val head = "HTTP/1.1 $status $reason\r\nContent-Type: text/plain; charset=utf-8\r\nContent-Length: ${bytes.size}\r\nConnection: close\r\n\r\n"
        out.write(head.toByteArray(Charsets.ISO_8859_1))
        out.write(bytes)
        out.flush()
    }

    companion object {
        const val LOGICAL_ID_PREFIX = "smb://"

        fun buildLogicalTrackId(shareId: String, relativePath: String): String {
            val cleanRel = relativePath.replace('\\', '/').trimStart('/')
            return "$LOGICAL_ID_PREFIX$shareId/$cleanRel"
        }

        fun parseByteRange(rangeHeader: String?, totalSize: Long): Pair<Long, Long>? {
            if (rangeHeader.isNullOrBlank() || totalSize <= 0L) return null
            val spec = rangeHeader.trim().removePrefix("bytes=").substringBefore(',').trim()
            val parts = spec.split('-', limit = 2)
            if (parts.size != 2) return null
            val startStr = parts[0].trim()
            val endStr = parts[1].trim()
            return if (startStr.isEmpty()) {
                val suffix = endStr.toLongOrNull() ?: return null
                val start = (totalSize - suffix).coerceAtLeast(0L)
                start to (totalSize - 1L)
            } else {
                val start = startStr.toLongOrNull()?.coerceIn(0L, totalSize - 1L) ?: return null
                val end = if (endStr.isEmpty()) totalSize - 1L
                else (endStr.toLongOrNull() ?: (totalSize - 1L)).coerceIn(start, totalSize - 1L)
                start to end
            }
        }

        private fun parseQueryParams(query: String): Map<String, String> {
            if (query.isBlank()) return emptyMap()
            return query.split('&').mapNotNull { pair ->
                val idx = pair.indexOf('=')
                if (idx <= 0) return@mapNotNull null
                val k = runCatching { URLDecoder.decode(pair.substring(0, idx), "UTF-8") }.getOrDefault(pair.substring(0, idx))
                val v = runCatching { URLDecoder.decode(pair.substring(idx + 1), "UTF-8") }.getOrDefault(pair.substring(idx + 1))
                k to v
            }.toMap()
        }

        private fun guessAudioMime(path: String): String = when (path.substringAfterLast('.', "").lowercase()) {
            "flac" -> "audio/flac"
            "mp3" -> "audio/mpeg"
            "m4a", "m4b", "aac" -> "audio/mp4"
            "wav" -> "audio/wav"
            "ogg" -> "audio/ogg"
            "opus" -> "audio/opus"
            else -> "application/octet-stream"
        }
    }
}

class SmbShareConfigStore(storageDir: File) {
    private val json = Json { ignoreUnknownKeys = true; prettyPrint = true }
    private val credentialVault = CredentialVault(storageDir)
    private val file = File(storageDir, "smb_shares.json")
    private val _shares = MutableStateFlow<List<SmbShareConfig>>(emptyList())
    val shares: StateFlow<List<SmbShareConfig>> = _shares.asStateFlow()

    init {
        storageDir.mkdirs()
        if (file.exists()) {
            runCatching {
                val rawList = json.decodeFromString<List<SmbShareConfig>>(file.readText(Charsets.UTF_8))
                val needsMigration = rawList.any { it.password.isNotEmpty() && !credentialVault.isEncrypted(it.password) }
                val decrypted = rawList.map { cfg ->
                    cfg.copy(password = credentialVault.decryptSecret(cfg.password))
                }
                _shares.value = decrypted
                if (needsMigration) {
                    persist(decrypted)
                }
            }
        }
    }

    suspend fun upsert(config: SmbShareConfig) = withContext(Dispatchers.IO) {
        Smb2Endpoint.parse(config.smbUrl, config.basePath)
        val cleaned = config.copy(
            name = config.name.trim().ifBlank { "局域网 SMB 共享" },
            smbUrl = config.smbUrl.trim()
        )
        val updated = _shares.value.filterNot { it.id == cleaned.id } + cleaned
        _shares.value = updated
        persist(updated)
    }

    suspend fun remove(id: String) = withContext(Dispatchers.IO) {
        val updated = _shares.value.filterNot { it.id == id }
        _shares.value = updated
        persist(updated)
    }

    private fun persist(list: List<SmbShareConfig>) {
        val encrypted = list.map { cfg ->
            cfg.copy(password = credentialVault.encryptSecret(cfg.password))
        }
        CredentialVault.writeAtomicOwnerOnlyText(file, json.encodeToString(encrypted))
    }
}
