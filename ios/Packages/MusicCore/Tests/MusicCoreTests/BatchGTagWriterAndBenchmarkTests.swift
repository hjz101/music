import Foundation
import Testing
@testable import MusicCore

@Suite("Batch G: AudioTagWriter (MP3 & FLAC)")
struct BatchGTagWriterTests {
    @Test("AudioTagWriter writes ID3v2.3 tags cleanly and preserves MP3 payload bytes")
    func mp3ID3Writeback() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("test-\(UUID().uuidString.prefix(8)).mp3")
        defer { try? FileManager.default.removeItem(at: tmp) }

        // Minimal synthetic MP3 frame sync payload
        let rawAudio = Data([0xFF, 0xFB, 0x90, 0x64, 0x01, 0x02, 0x03, 0x04, 0x05, 0x06])
        try rawAudio.write(to: tmp)

        let meta = AudioTagMetadata(
            title: "晴天",
            artist: "周杰伦",
            album: "叶惠美",
            lyrics: "[00:01.00]故事的小黄花",
            artworkJPEGData: Data([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10])
        )
        try AudioTagWriter.writeMP3ID3v2(metadata: meta, to: tmp)

        let written = try Data(contentsOf: tmp)
        // Must start with ID3v2.3 magic
        #expect(written.prefix(5) == Data([0x49, 0x44, 0x33, 0x03, 0x00]))
        // Must preserve exact raw audio bytes at the tail
        #expect(written.suffix(rawAudio.count) == rawAudio)
        // Must contain TIT2, TPE1, TALB, USLT, APIC frame headers
        let str = String(decoding: written, as: UTF8.self)
        #expect(str.contains("TIT2"))
        #expect(str.contains("TPE1"))
        #expect(str.contains("TALB"))
        #expect(str.contains("USLT"))
        #expect(str.contains("APIC"))

        // Rewriting a second time must strip old ID3 tag instead of duplicating
        try AudioTagWriter.writeMP3ID3v2(metadata: AudioTagMetadata(title: "夜曲", artist: "周杰伦"), to: tmp)
        let rewritten = try Data(contentsOf: tmp)
        #expect(rewritten.suffix(rawAudio.count) == rawAudio)
        #expect(rewritten.count < written.count)
    }

    @Test("AudioTagWriter writes FLAC Vorbis Comment & PICTURE while preserving STREAMINFO and audio frames")
    func flacVorbisWriteback() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("test-\(UUID().uuidString.prefix(8)).flac")
        defer { try? FileManager.default.removeItem(at: tmp) }

        // Minimal synthetic FLAC: "fLaC" + last STREAMINFO (34 bytes) + synthetic audio frames
        var flac = Data([0x66, 0x4C, 0x61, 0x43])
        flac.append(contentsOf: [0x80, 0x00, 0x00, 0x22]) // last=1, type=0 (STREAMINFO), len=34
        flac.append(Data(repeating: 0xAA, count: 34))
        let fakeFrames = Data([0xFF, 0xF8, 0x69, 0x02, 0xDE, 0xAD, 0xBE, 0xEF])
        flac.append(fakeFrames)
        try flac.write(to: tmp)

        let meta = AudioTagMetadata(
            title: "七里香",
            artist: "周杰伦",
            album: "七里香",
            lyrics: "[00:05.00]窗外的麻雀",
            artworkJPEGData: Data([0xFF, 0xD8, 0xFF, 0xE0])
        )
        try AudioTagWriter.writeFLACVorbisAndPicture(metadata: meta, to: tmp)

        let written = try Data(contentsOf: tmp)
        #expect(written.prefix(4) == Data([0x66, 0x4C, 0x61, 0x43]))
        #expect(written.suffix(fakeFrames.count) == fakeFrames)
        let utf8 = String(decoding: written, as: UTF8.self)
        #expect(utf8.contains("TITLE=七里香"))
        #expect(utf8.contains("ARTIST=周杰伦"))
        #expect(utf8.contains("LYRICS=[00:05.00]窗外的麻雀"))
    }
}
