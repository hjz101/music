import Foundation
import Testing
@testable import MusicCore

@Suite("M12.4 Wi-Fi LAN Transfer HTTP & Security Policy")
struct M12WiFiTransferTests {
    @Test("Filename sanitizer strips directory traversal, control chars, and dotfiles")
    func filenameSanitization() {
        #expect(WiFiTransferPolicy.sanitizeFileName("../../etc/passwd") == "passwd")
        #expect(WiFiTransferPolicy.sanitizeFileName("C:\\Users\\demo\\晴天.flac") == "晴天.flac")
        #expect(WiFiTransferPolicy.sanitizeFileName("..hidden.mp3") == nil)
        #expect(WiFiTransferPolicy.sanitizeFileName(".env") == nil)
        #expect(WiFiTransferPolicy.sanitizeFileName("song\0name.mp3") == "songname.mp3")
    }

    @Test("Upload classification enforces allowlist and plugin-script opt-in")
    func uploadClassification() {
        #expect(WiFiTransferPolicy.classifyUpload(fileName: "track.FLAC", allowPluginScripts: false) == .audio(extensionName: "flac"))
        #expect(WiFiTransferPolicy.classifyUpload(fileName: "song.lrc", allowPluginScripts: false) == .lyric)
        #expect(WiFiTransferPolicy.classifyUpload(fileName: "source.js", allowPluginScripts: false) == nil)
        #expect(WiFiTransferPolicy.classifyUpload(fileName: "source.js", allowPluginScripts: true) == .pluginScript)
        #expect(WiFiTransferPolicy.classifyUpload(fileName: "evil.sh", allowPluginScripts: true) == nil)
    }

    @Test("Private LAN host check allows RFC1918/loopback/ULA and rejects public IPs")
    func privateLANHostValidation() {
        #expect(WiFiTransferPolicy.isPrivateLANHost("192.168.1.42"))
        #expect(WiFiTransferPolicy.isPrivateLANHost("10.0.0.5"))
        #expect(WiFiTransferPolicy.isPrivateLANHost("172.16.0.1"))
        #expect(WiFiTransferPolicy.isPrivateLANHost("172.31.255.254"))
        #expect(WiFiTransferPolicy.isPrivateLANHost("127.0.0.1"))
        #expect(WiFiTransferPolicy.isPrivateLANHost("::ffff:192.168.31.88"))
        #expect(WiFiTransferPolicy.isPrivateLANHost("fe80::1%en0"))
        #expect(WiFiTransferPolicy.isPrivateLANHost("fd12:3456::1"))

        #expect(!WiFiTransferPolicy.isPrivateLANHost("8.8.8.8"))
        #expect(!WiFiTransferPolicy.isPrivateLANHost("172.32.0.1"))
        #expect(!WiFiTransferPolicy.isPrivateLANHost("2001:4860:4860::8888"))
        #expect(!WiFiTransferPolicy.isPrivateLANHost("example.com"))
    }

    @Test("HTTP request head parses method, path, headers, PIN, and percent-encoded filename")
    func httpRequestHeadParsing() {
        let raw = "POST /upload?ignored=1 HTTP/1.1\r\nHost: 192.168.1.8:8088\r\nContent-Length: 1024\r\nX-Transfer-Pin: 482910\r\nX-File-Name: %E6%99%B4%E5%A4%A9.flac\r\n\r\nBODY"
        let head = WiFiHTTPRequestHead.parse(from: Data(raw.utf8))
        #expect(head?.method == "POST")
        #expect(head?.path == "/upload")
        #expect(head?.contentLength == 1024)
        #expect(head?.transferPin == "482910")
        #expect(head?.decodedFileName == "晴天.flac")
        #expect(WiFiTransferPolicy.constantTimeEquals("482910", "482910"))
        #expect(!WiFiTransferPolicy.constantTimeEquals("482910", "482911"))
    }
}
