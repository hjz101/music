package com.hjz101.music

import com.hjz101.music.lyrics.LrcParser
import com.hjz101.music.model.AudioQuality
import com.hjz101.music.model.PluginProtocolKind
import com.hjz101.music.plugin.LogRedactor
import com.hjz101.music.plugin.NativeCryptoBridge
import com.hjz101.music.plugin.PluginDetectionResult
import com.hjz101.music.plugin.PluginFormatDetector
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class PluginFormatAndLrcTest {
    @Test
    fun detectsMusicFreeLxQtCr3AndRejectsEncryptedBlobs() {
        val mf = PluginFormatDetector.detect("module.exports = { platform: 'qq', search() {} };")
        assertTrue(mf is PluginDetectionResult.Supported && mf.protocol == PluginProtocolKind.MUSICFREE)

        val lx = PluginFormatDetector.detect("// @name DemoLX\n// @version 1.2.0\nglobalThis.lx.on(lx.EVENT_NAMES.request, () => {});")
        assertTrue(lx is PluginDetectionResult.Supported && lx.protocol == PluginProtocolKind.LX && lx.headerName == "DemoLX")

        val qt = PluginFormatDetector.detect("globalThis.MusicPlugin = { info: { name: 'DemoQT' }, async getMusicUrl() {} };")
        assertTrue(qt is PluginDetectionResult.Supported && qt.protocol == PluginProtocolKind.QT)

        val cr3 = PluginFormatDetector.detect("exports.manifest = { manifestVersion: 3, engines: { logicRuntime: 'ceru-js@1' } };")
        assertTrue(cr3 is PluginDetectionResult.Supported && cr3.protocol == PluginProtocolKind.CR3)

        val encrypted = PluginFormatDetector.detect("CR3:encrypted-blob")
        assertTrue(encrypted is PluginDetectionResult.Unsupported)
    }

    @Test
    fun nativeCryptoHandlesShortAesKeyEmptyHmacAndNullJson() {
        // Short AES key (<16 bytes) must pad instead of throwing InvalidKeyException
        val encHex = NativeCryptoBridge.handle(
            "aes_encrypt",
            """{"text":"secret","key":"shortkey","iv":null,"mode":"ecb"}"""
        )
        assertTrue(encHex.isNotEmpty())

        // Empty HMAC key must follow RFC 2104 (zero-padded block) without throwing
        val hmac = NativeCryptoBridge.handle("hmac_sha256", """{"text":"abc","key":""}""")
        assertEquals(64, hmac.length)

        // Expanded LogRedactor coverage
        val sensitive = "https://alice:hunter2@api.test/v1?vkey=999 CERU_KEY-secret123 Bearer eyJabc x-api-key=topsecret"
        val clean = LogRedactor.redact(sensitive)
        assertTrue(!clean.contains("hunter2"))
        assertTrue(!clean.contains("999"))
        assertTrue(!clean.contains("secret123"))
        assertTrue(!clean.contains("eyJabc"))
        assertTrue(!clean.contains("topsecret"))
    }

    @Test
    fun parsesStandardEnhancedYrcAndBilingualLrc() {
        val main = "[offset:500]\n[00:10.50]<00:10.50>Hello <00:11.00>World\n[12500,2000](12500,500,0)Second (13000,500,0)Line"
        val trans = "[00:10.50]你好世界"
        val doc = LrcParser.parse(main, trans)

        assertTrue(doc.isSynced)
        assertEquals(2, doc.lines.size)
        assertEquals(10.0, doc.lines[0].timeSec, 0.01)
        assertEquals("Hello World", doc.lines[0].text)
        assertEquals("你好世界", doc.lines[0].translation)
        assertEquals("Second Line", doc.lines[1].text)
        assertEquals(0, doc.activeLineIndex(10.2))
        assertEquals(1, doc.activeLineIndex(12.2))
    }

    @Test
    fun nativeCryptoAndRedactorAndQualityChain() {
        assertEquals("5d41402abc4b2a76b9719d911017c592", NativeCryptoBridge.handle("md5", """{"text":"hello"}"""))
        assertEquals(
            "2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824",
            NativeCryptoBridge.handle("sha256", """{"text":"hello"}""")
        )

        val redacted = LogRedactor.redact("https://api.test/stream?id=1&token=abc123&s=salt99")
        assertTrue(redacted.contains("token=<redacted>"))
        assertTrue(redacted.contains("s=<redacted>"))
        assertTrue(!redacted.contains("abc123"))

        assertEquals(listOf(AudioQuality.FLAC, AudioQuality.Q320K, AudioQuality.Q128K), AudioQuality.FLAC.fallbackChain())
    }
}
