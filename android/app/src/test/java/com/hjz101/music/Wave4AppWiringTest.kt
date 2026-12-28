package com.hjz101.music

import com.hjz101.music.hardware.MusicAlarmAndSleepService
import com.hjz101.music.model.Track
import com.hjz101.music.playback.MusicPlayerController
import com.hjz101.music.plugin.ShimSources
import com.hjz101.music.remote.NetworkProxyRoutingStore
import com.hjz101.music.storage.PluginRepository
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import java.io.ByteArrayInputStream
import java.io.File
import java.nio.file.Files

class Wave4AppWiringTest {

    @Test
    fun readBoundedUtf8ReadsMultiChunkUtf8AndRejectsOversizedStreams() {
        val sample = "欣然音源插件 // ".repeat(1200) // > 8 KB multi-byte UTF-8 across chunk boundaries
        val bytes = sample.toByteArray(Charsets.UTF_8)
        assertTrue("Expected test payload > 8 KB", bytes.size > 8 * 1024)

        val exactRead = MainActivity.readBoundedUtf8(ByteArrayInputStream(bytes), maxBytes = bytes.size)
        assertEquals(sample, exactRead)

        try {
            MainActivity.readBoundedUtf8(ByteArrayInputStream(bytes), maxBytes = bytes.size - 1)
            fail("Expected readBoundedUtf8 to reject stream larger than maxBytes")
        } catch (expected: IllegalStateException) {
            assertTrue(expected.message.orEmpty().contains("上限"))
        }
    }

    @Test
    fun externalPluginImportValidatorEnforcesHttpsAndPublicHosts() {
        // Reject cleartext HTTP
        assertNull(MusicApplication.validateExternalPluginImportUrl("http://example.com/plugin.js"))
        assertNull(MusicApplication.validateExternalPluginImportUrl("HTTP://example.com/plugins.json"))

        // Reject loopback, RFC1918 private LAN, link-local, IPv6 loopback, and .local/.internal
        assertNull(MusicApplication.validateExternalPluginImportUrl("https://127.0.0.1/plugin.js"))
        assertNull(MusicApplication.validateExternalPluginImportUrl("https://localhost:8443/plugin.js"))
        assertNull(MusicApplication.validateExternalPluginImportUrl("https://192.168.1.1/plugin.js"))
        assertNull(MusicApplication.validateExternalPluginImportUrl("https://10.0.0.8/plugin.js"))
        assertNull(MusicApplication.validateExternalPluginImportUrl("https://169.254.169.254/latest/meta-data"))
        assertNull(MusicApplication.validateExternalPluginImportUrl("https://[::1]/plugin.js"))
        assertNull(MusicApplication.validateExternalPluginImportUrl("https://nas.local/plugin.js"))

        // Reject embedded credentials and non-HTTP schemes
        assertNull(MusicApplication.validateExternalPluginImportUrl("https://user:pass@example.com/plugin.js"))
        assertNull(MusicApplication.validateExternalPluginImportUrl("file:///etc/hosts"))
        assertNull(MusicApplication.validateExternalPluginImportUrl("javascript:alert(1)"))

        // Accept public HTTPS URL
        val accepted = MusicApplication.validateExternalPluginImportUrl("https://example.com/plugin.js")
        assertEquals("https://example.com/plugin.js", accepted)
    }

    @Test
    fun untrustedRemoteTrackUriGuardRejectsLocalFileAndContentUris() {
        val blockedTracks = listOf(
            Track(id = "file:///data/user/0/com.hjz101.music/files/secret.flac", sourceId = "remote", title = "A", artist = "B"),
            Track(id = "FILE:///sdcard/Music/demo.mp3", sourceId = "direct_url", title = "A", artist = "B"),
            Track(id = "content://media/external/audio/media/42", sourceId = "remote", title = "A", artist = "B"),
            Track(id = "CONTENT://com.android.providers.downloads/1", sourceId = "direct_url", title = "A", artist = "B"),
            Track(id = "/data/local/tmp/sample.wav", sourceId = "remote", title = "A", artist = "B"),
            Track(id = "android.resource://com.hjz101.music/raw/test", sourceId = "remote", title = "A", artist = "B"),
            Track(id = "12345", sourceId = "local", title = "Local Track", artist = "Artist")
        )
        for (track in blockedTracks) {
            assertFalse("Expected untrusted track to be rejected: ${track.id}", MusicPlayerController.isAllowedUntrustedTrack(track))
        }

        val allowedTracks = listOf(
            Track(id = "https://cdn.example.com/audio/song.flac", sourceId = "direct_url", title = "A", artist = "B"),
            Track(id = "http://192.168.1.20:4533/rest/stream?id=1", sourceId = "remote", title = "A", artist = "B"),
            Track(id = "smb://share-1/Music/track.flac", sourceId = "share-1", platformCode = "smb", title = "A", artist = "B"),
            Track(id = "1859245776", sourceId = "plugin-wy", platformCode = "wy", title = "Catalog Track", artist = "Singer")
        )
        for (track in allowedTracks) {
            assertTrue("Expected remote track to be allowed: ${track.id}", MusicPlayerController.isAllowedUntrustedTrack(track))
        }
    }

    @Test
    fun manifestAndNetworkSecurityConfigAreHardenedWithNonExportedAlarmReceiver() {
        val manifestFile = listOf(
            File("src/main/AndroidManifest.xml"),
            File("android/app/src/main/AndroidManifest.xml")
        ).firstOrNull { it.exists() }
        assertNotNull("AndroidManifest.xml should exist", manifestFile)
        val manifest = manifestFile!!.readText(Charsets.UTF_8)

        assertTrue(manifest.contains("""android:allowBackup="false""""))
        assertFalse(manifest.contains("""android:allowBackup="true""""))
        assertTrue(manifest.contains("""android:networkSecurityConfig="@xml/network_security_config""""))
        assertFalse(manifest.contains("""android:usesCleartextTraffic="true""""))
        assertTrue(manifest.contains("""android:name=".hardware.MusicAlarmReceiver""""))
        assertTrue(manifest.contains("""android:exported="false""""))
        assertTrue(manifest.contains(MusicAlarmAndSleepService.ACTION_MUSIC_ALARM))

        val nscFile = listOf(
            File("src/main/res/xml/network_security_config.xml"),
            File("android/app/src/main/res/xml/network_security_config.xml")
        ).firstOrNull { it.exists() }
        assertNotNull("network_security_config.xml should exist", nscFile)
        val nsc = nscFile!!.readText(Charsets.UTF_8)

        assertTrue(nsc.contains("""cleartextTrafficPermitted="false""""))
        assertTrue(nsc.contains("""cleartextTrafficPermitted="true""""))
        assertTrue(nsc.contains(">127.0.0.1<"))
        assertTrue(nsc.contains(">localhost<"))
    }

    @Test
    fun pluginRepositoryAcceptsOptionalProxyRoutingStore() {
        val tempDir = Files.createTempDirectory("wave4-plugin-repo").toFile()
        try {
            val shims = ShimSources("", "", "", "", "")
            val proxyStore = NetworkProxyRoutingStore(tempDir)
            val repoWithProxy = PluginRepository(
                storageDir = tempDir,
                shims = shims,
                proxyRoutingStore = proxyStore
            )
            val repoDefault = PluginRepository(
                storageDir = tempDir,
                shims = shims
            )
            assertNotNull(repoWithProxy)
            assertNotNull(repoDefault)
        } finally {
            tempDir.deleteRecursively()
        }
    }
}
