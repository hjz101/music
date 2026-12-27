import AVFoundation
import Foundation
import SwiftData
import Testing
@testable import MusicCore

// MARK: - Binary Synthesis Helpers

private func appendUInt16BE(_ data: inout Data, _ value: UInt16) {
    var v = value.bigEndian
    withUnsafeBytes(of: &v) { data.append(contentsOf: $0) }
}

private func appendUInt32LE(_ data: inout Data, _ value: UInt32) {
    var v = value.littleEndian
    withUnsafeBytes(of: &v) { data.append(contentsOf: $0) }
}

private func appendUInt32BE(_ data: inout Data, _ value: UInt32) {
    var v = value.bigEndian
    withUnsafeBytes(of: &v) { data.append(contentsOf: $0) }
}

private func appendUInt64LE(_ data: inout Data, _ value: UInt64) {
    var v = value.littleEndian
    withUnsafeBytes(of: &v) { data.append(contentsOf: $0) }
}

private func appendUInt64BE(_ data: inout Data, _ value: UInt64) {
    var v = value.bigEndian
    withUnsafeBytes(of: &v) { data.append(contentsOf: $0) }
}

/// Generates 1-bit Sigma-Delta modulated PDM bytes for a pure sine wave at `toneHz`.
private func synthesizeSigmaDeltaDSDBytes(
    sampleRate: Int,
    toneHz: Double,
    amplitude: Double,
    bitCount: Int,
    lsbFirst: Bool
) -> Data {
    let byteCount = (bitCount + 7) / 8
    var out = Data(count: byteCount)
    var integrator = 0.0
    var feedback = 0.0
    let angularStep = 2.0 * .pi * toneHz / Double(sampleRate)

    out.withUnsafeMutableBytes { rawBuf in
        guard let ptr = rawBuf.bindMemory(to: UInt8.self).baseAddress else { return }
        for byteIdx in 0..<byteCount {
            var byteVal: UInt8 = 0
            let baseSample = byteIdx * 8
            for bit in 0..<8 {
                let sampleIdx = baseSample + bit
                let target = sampleIdx < bitCount ? amplitude * sin(angularStep * Double(sampleIdx)) : 0.0
                integrator += (target - feedback)
                let isOne = integrator >= 0.0
                feedback = isOne ? 1.0 : -1.0
                if isOne {
                    if lsbFirst {
                        byteVal |= (1 << bit)
                    } else {
                        byteVal |= (1 << (7 - bit))
                    }
                }
            }
            ptr[byteIdx] = byteVal
        }
    }
    return out
}

/// Builds a minimal valid ID3v2.3 tag with UTF-8 text frames.
private func makeID3v23Tag(title: String, artist: String, album: String, year: String, track: String) -> Data {
    func textFrame(_ id: String, _ text: String) -> Data {
        var payload = Data([0x03]) // UTF-8
        payload.append(Data(text.utf8))
        var frame = Data(id.utf8)
        appendUInt32BE(&frame, UInt32(payload.count))
        frame.append(contentsOf: [0, 0]) // flags
        frame.append(payload)
        return frame
    }

    var body = Data()
    body.append(textFrame("TIT2", title))
    body.append(textFrame("TPE1", artist))
    body.append(textFrame("TALB", album))
    body.append(textFrame("TYER", year))
    body.append(textFrame("TRCK", track))

    let size = UInt32(body.count)
    var tag = Data("ID3".utf8)
    tag.append(contentsOf: [3, 0, 0]) // v2.3.0, flags = 0
    tag.append(UInt8((size >> 21) & 0x7F))
    tag.append(UInt8((size >> 14) & 0x7F))
    tag.append(UInt8((size >> 7) & 0x7F))
    tag.append(UInt8(size & 0x7F))
    tag.append(body)
    return tag
}

/// Synthesizes a valid Sony `.dsf` stereo file with 4096-byte interleaved channel blocks and an embedded ID3v2 tag.
private func makeSyntheticDSF(
    sampleRate: Int = 2_822_400,
    toneHz: Double = 1_000.0,
    durationSeconds: Double = 0.08,
    blockSize: Int = 4096,
    title: String = "DSD 1kHz Sine Test",
    artist: String = "Test Orchestra",
    album: String = "SACD Reference"
) -> Data {
    let channels = 2
    let sampleCount = UInt64(Double(sampleRate) * durationSeconds)
    let rawChBytes = Int((sampleCount + 7) / 8)
    let blockCount = (rawChBytes + blockSize - 1) / blockSize
    let paddedChBytes = blockCount * blockSize

    let leftStream = synthesizeSigmaDeltaDSDBytes(
        sampleRate: sampleRate,
        toneHz: toneHz,
        amplitude: 0.4,
        bitCount: paddedChBytes * 8,
        lsbFirst: true
    )
    let rightStream = synthesizeSigmaDeltaDSDBytes(
        sampleRate: sampleRate,
        toneHz: toneHz,
        amplitude: 0.4,
        bitCount: paddedChBytes * 8,
        lsbFirst: true
    )

    var audioPayload = Data()
    audioPayload.reserveCapacity(paddedChBytes * channels)
    for b in 0..<blockCount {
        let start = b * blockSize
        let end = start + blockSize
        audioPayload.append(leftStream[start..<end])
        audioPayload.append(rightStream[start..<end])
    }

    let id3Tag = makeID3v23Tag(title: title, artist: artist, album: album, year: "2026", track: "1/10")

    let dsdChunkSize: UInt64 = 28
    let fmtChunkSize: UInt64 = 52
    let dataChunkSize: UInt64 = 12 + UInt64(audioPayload.count)
    let metadataOffset: UInt64 = dsdChunkSize + fmtChunkSize + dataChunkSize
    let totalFileSize: UInt64 = metadataOffset + UInt64(id3Tag.count)

    var dsf = Data()
    // DSD chunk (28 bytes)
    dsf.append(Data("DSD ".utf8))
    appendUInt64LE(&dsf, dsdChunkSize)
    appendUInt64LE(&dsf, totalFileSize)
    appendUInt64LE(&dsf, metadataOffset)

    // fmt chunk (52 bytes)
    dsf.append(Data("fmt ".utf8))
    appendUInt64LE(&dsf, fmtChunkSize)
    appendUInt32LE(&dsf, 1) // format version
    appendUInt32LE(&dsf, 0) // DSD raw
    appendUInt32LE(&dsf, 2) // stereo channelType
    appendUInt32LE(&dsf, UInt32(channels))
    appendUInt32LE(&dsf, UInt32(sampleRate))
    appendUInt32LE(&dsf, 1) // LSB-first 1-bit
    appendUInt64LE(&dsf, sampleCount)
    appendUInt32LE(&dsf, UInt32(blockSize))
    appendUInt32LE(&dsf, 0) // reserved

    // data chunk
    dsf.append(Data("data".utf8))
    appendUInt64LE(&dsf, dataChunkSize)
    dsf.append(audioPayload)

    // Embedded ID3v2 tag
    dsf.append(id3Tag)
    return dsf
}

/// Synthesizes a valid Philips `.dff` (DSDIFF) file.
private func makeSyntheticDFF(
    sampleRate: Int = 5_644_800,
    channels: Int = 2,
    compression: String = "DSD ",
    durationSeconds: Double = 0.02,
    title: String = "DSD128 Master",
    artist: String = "Philips Studio"
) -> Data {
    func chunk(_ id: String, payload: Data) -> Data {
        var out = Data(id.utf8)
        appendUInt64BE(&out, UInt64(payload.count))
        out.append(payload)
        if payload.count % 2 == 1 {
            out.append(0)
        }
        return out
    }

    // PROP -> SND + FS + CHNL + CMPR
    var fsPayload = Data()
    appendUInt32BE(&fsPayload, UInt32(sampleRate))

    var chnlPayload = Data()
    appendUInt16BE(&chnlPayload, UInt16(channels))
    if channels == 2 {
        chnlPayload.append(Data("SLFTSRGT".utf8))
    } else {
        for _ in 0..<channels { chnlPayload.append(Data("MONO".utf8)) }
    }

    let cmprPayload = Data(compression.utf8) + Data([0])

    var propPayload = Data("SND ".utf8)
    propPayload.append(chunk("FS  ", payload: fsPayload))
    propPayload.append(chunk("CHNL", payload: chnlPayload))
    propPayload.append(chunk("CMPR", payload: cmprPayload))

    // DIIN -> DITI + DIAR
    func diinTextChunk(_ id: String, _ text: String) -> Data {
        let bytes = Data(text.utf8)
        var p = Data()
        appendUInt32BE(&p, UInt32(bytes.count))
        p.append(bytes)
        return chunk(id, payload: p)
    }
    var diinPayload = Data()
    diinPayload.append(diinTextChunk("DITI", title))
    diinPayload.append(diinTextChunk("DIAR", artist))

    // DSD audio chunk (byte-interleaved MSB-first)
    let bitsPerCh = Int(Double(sampleRate) * durationSeconds)
    let bytesPerCh = (bitsPerCh + 7) / 8
    let monoStream = synthesizeSigmaDeltaDSDBytes(
        sampleRate: sampleRate,
        toneHz: 1_000.0,
        amplitude: 0.35,
        bitCount: bytesPerCh * 8,
        lsbFirst: false
    )
    var interleaved = Data(count: bytesPerCh * channels)
    interleaved.withUnsafeMutableBytes { outBuf in
        monoStream.withUnsafeBytes { inBuf in
            guard let dst = outBuf.bindMemory(to: UInt8.self).baseAddress,
                  let src = inBuf.bindMemory(to: UInt8.self).baseAddress else { return }
            for i in 0..<bytesPerCh {
                let b = src[i]
                for c in 0..<channels {
                    dst[i * channels + c] = b
                }
            }
        }
    }

    let audioChunkID = compression.trimmingCharacters(in: .whitespaces) == "DST" ? "DST " : "DSD "
    var body = Data("DSD ".utf8)
    body.append(chunk("PROP", payload: propPayload))
    body.append(chunk("DIIN", payload: diinPayload))
    body.append(chunk(audioChunkID, payload: interleaved))

    var dff = Data("FRM8".utf8)
    appendUInt64BE(&dff, UInt64(body.count))
    dff.append(body)
    return dff
}

/// Synthesizes an OggS page for Ogg-Vorbis tests.
private func makeVorbisOggPage(
    headerType: UInt8,
    granule: UInt64,
    serial: UInt32,
    sequence: UInt32,
    packets: [Data]
) -> Data {
    var segments: [UInt8] = []
    var payload = Data()
    for packet in packets {
        payload.append(packet)
        var remaining = packet.count
        while remaining >= 255 {
            segments.append(255)
            remaining -= 255
        }
        segments.append(UInt8(remaining))
    }

    var page = Data("OggS".utf8)
    page.append(0)
    page.append(headerType)
    appendUInt64LE(&page, granule)
    appendUInt32LE(&page, serial)
    appendUInt32LE(&page, sequence)
    appendUInt32LE(&page, 0)
    page.append(UInt8(segments.count))
    page.append(contentsOf: segments)
    page.append(payload)
    return page
}

/// Computes single-bin DFT magnitude at `targetHz` for a normalized float signal.
private func dftMagnitude(samples: UnsafePointer<Float>, count: Int, sampleRate: Double, targetHz: Double) -> Double {
    var real = 0.0
    var imag = 0.0
    let omega = 2.0 * .pi * targetHz / sampleRate
    for i in 0..<count {
        let s = Double(samples[i])
        let angle = omega * Double(i)
        real += s * cos(angle)
        imag -= s * sin(angle)
    }
    return hypot(real, imag) / Double(count)
}

// MARK: - Test Suite

@Suite("Batch AC: Native Lossless Soft-Decoder (DSD64/128 & Ogg-Vorbis)")
struct BatchAC_LosslessSoftDecoderTests {

    @Test("Cancelled DSD work must never publish or leave partially decoded files")
    func cancellationDoesNotPublishDecodedAudio() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("fixture.dsf")
        try makeSyntheticDSF(durationSeconds: 0.04).write(to: source)
        let job = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await NativeDSDDecoder.decodeToCachedCAF(sourceURL: source, cacheDirectory: root)
        }
        await #expect(throws: CancellationError.self) { _ = try await job.value }
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path) == ["fixture.dsf"])
    }

    @Test("DSD64 .dsf 1-bit Sigma-Delta 1 kHz sine wave decodes via 64-tap FIR to 88.2 kHz CAF with dominant 1 kHz spectral peak")
    func dsfEndToEndRealPCMDecodingAndSpectralCheck() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("batchac-dsf-\(UUID().uuidString)")
        let cacheDir = root.appendingPathComponent("DSDDecodedCAF", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let dsfURL = root.appendingPathComponent("sine_1khz.dsf")
        let dsfData = makeSyntheticDSF(
            sampleRate: 2_822_400,
            toneHz: 1_000.0,
            durationSeconds: 0.08,
            blockSize: 4096,
            title: "DSD 1kHz Sine Test",
            artist: "Test Orchestra",
            album: "SACD Reference"
        )
        try dsfData.write(to: dsfURL)

        // 1. Inspect metadata & embedded ID3v2
        let meta = try #require(NativeDSDDecoder.inspectDSD(fileURL: dsfURL))
        #expect(meta.container == .dsf)
        #expect(meta.rateTier == .dsd64)
        #expect(meta.sampleRate == 2_822_400)
        #expect(meta.channels == 2)
        #expect(meta.bitsPerSample == 1)
        #expect(meta.lsbFirst == true)
        #expect(meta.blockSizePerChannel == 4096)
        #expect(abs(meta.durationSeconds - 0.08) < 0.001)
        #expect(meta.title == "DSD 1kHz Sine Test")
        #expect(meta.artist == "Test Orchestra")
        #expect(meta.album == "SACD Reference")
        #expect(meta.year == "2026")
        #expect(meta.trackNumber == 1)

        // 2. Decode 1-bit PDM -> 88.2 kHz 32-bit Float PCM .caf (+6 dB gain, soft limiter on)
        let options = NativeDSDDecodeOptions(
            targetSampleRate: .hz88200,
            gainBoostDB: 6.0,
            softLimiterEnabled: true
        )
        let cafURL = try await NativeDSDDecoder.decodeToCachedCAF(
            sourceURL: dsfURL,
            options: options,
            cacheDirectory: cacheDir
        )
        #expect(cafURL.pathExtension == "caf")
        #expect(FileManager.default.fileExists(atPath: cafURL.path))

        // Verify cache hit returns identical path
        let cachedURL = try await NativeDSDDecoder.decodeToCachedCAF(
            sourceURL: dsfURL,
            options: options,
            cacheDirectory: cacheDir
        )
        #expect(cachedURL == cafURL)

        // 3. Read back PCM via AVAudioFile and verify waveform & 1 kHz spectral dominance
        let audioFile = try AVAudioFile(forReading: cafURL)
        #expect(audioFile.processingFormat.sampleRate == 88_200)
        #expect(audioFile.processingFormat.channelCount == 2)
        #expect(audioFile.length > 6_500 && audioFile.length <= 7_200)

        let frameCount = AVAudioFrameCount(audioFile.length)
        let pcmBuffer = try #require(AVAudioPCMBuffer(pcmFormat: audioFile.processingFormat, frameCapacity: frameCount))
        try audioFile.read(into: pcmBuffer)
        let left = try #require(pcmBuffer.floatChannelData?[0])
        let right = try #require(pcmBuffer.floatChannelData?[1])
        let count = Int(pcmBuffer.frameLength)
        #expect(count > 6_500)

        // Skip initial 16-sample FIR startup transient
        let startIdx = 16
        let evalCount = count - startIdx
        var sumSq = 0.0
        var maxAbs: Float = 0
        for i in startIdx..<count {
            let l = left[i]
            let r = right[i]
            #expect(l.isFinite && r.isFinite)
            #expect(abs(l) <= 1.0 && abs(r) <= 1.0)
            sumSq += Double(l) * Double(l)
            maxAbs = max(maxAbs, abs(l))
        }
        let rms = sqrt(sumSq / Double(evalCount))
        // Input 0.4 amplitude * +6 dB (~1.995) => ~0.798 peak => ~0.564 RMS
        #expect(rms > 0.35 && rms < 0.75)
        #expect(maxAbs > 0.5 && maxAbs <= 1.0)

        // Verify dominant spectral energy near 1 kHz vs competing frequencies
        let mag1k = dftMagnitude(samples: left.advanced(by: startIdx), count: evalCount, sampleRate: 88_200, targetHz: 1_000)
        let mag500 = dftMagnitude(samples: left.advanced(by: startIdx), count: evalCount, sampleRate: 88_200, targetHz: 500)
        let mag2k = dftMagnitude(samples: left.advanced(by: startIdx), count: evalCount, sampleRate: 88_200, targetHz: 2_000)
        let mag4k = dftMagnitude(samples: left.advanced(by: startIdx), count: evalCount, sampleRate: 88_200, targetHz: 4_000)
        let mag10k = dftMagnitude(samples: left.advanced(by: startIdx), count: evalCount, sampleRate: 88_200, targetHz: 10_000)

        #expect(mag1k > 0.30)
        #expect(mag1k > mag500 * 15.0)
        #expect(mag1k > mag2k * 15.0)
        #expect(mag1k > mag4k * 15.0)
        #expect(mag1k > mag10k * 15.0)
    }

    @Test("Philips .dff (DSDIFF) DSD128 header inspection, PCM decoding, and DST rejection")
    func dffHeaderInspectDecodeAndDSTRejection() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("batchac-dff-\(UUID().uuidString)")
        let cacheDir = root.appendingPathComponent("DSDDecodedCAF", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let dffURL = root.appendingPathComponent("master_dsd128.dff")
        let dffData = makeSyntheticDFF(
            sampleRate: 5_644_800,
            channels: 2,
            compression: "DSD ",
            durationSeconds: 0.02,
            title: "DSD128 Master",
            artist: "Philips Studio"
        )
        try dffData.write(to: dffURL)

        let meta = try #require(NativeDSDDecoder.inspectDSD(fileURL: dffURL))
        #expect(meta.container == .dff)
        #expect(meta.rateTier == .dsd128)
        #expect(meta.sampleRate == 5_644_800)
        #expect(meta.channels == 2)
        #expect(meta.lsbFirst == false)
        #expect(meta.isUncompressedDSD == true)
        #expect(abs(meta.durationSeconds - 0.02) < 0.001)
        #expect(meta.title == "DSD128 Master")
        #expect(meta.artist == "Philips Studio")

        // DSD128 (5.6448 MHz) -> 88.2 kHz (64:1 decimation)
        let cafURL = try await NativeDSDDecoder.decodeToCachedCAF(
            sourceURL: dffURL,
            options: NativeDSDDecodeOptions(targetSampleRate: .hz88200, gainBoostDB: 6.0, softLimiterEnabled: true),
            cacheDirectory: cacheDir
        )
        let decodedFile = try AVAudioFile(forReading: cafURL)
        #expect(decodedFile.processingFormat.sampleRate == 88_200)
        #expect(decodedFile.processingFormat.channelCount == 2)
        #expect(decodedFile.length > 1_500)

        // DST-compressed .dff must throw unsupportedDSDCompression
        let dstURL = root.appendingPathComponent("compressed.dff")
        try makeSyntheticDFF(compression: "DST ").write(to: dstURL)
        await #expect(throws: NativeLosslessDecoderError.unsupportedDSDCompression("DST")) {
            _ = try await NativeDSDDecoder.decodeToCachedCAF(sourceURL: dstURL, cacheDirectory: cacheDir)
        }
    }

    @Test("OggVorbisMetadataParser extracts identification header, Vorbis comments, and exact granule duration")
    func oggVorbisMetadataAndDurationParsing() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("batchac-vorbis-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        // Packet 0: \x01vorbis identification header (30 bytes)
        var idPacket = Data([0x01])
        idPacket.append(Data("vorbis".utf8))
        appendUInt32LE(&idPacket, 0) // version 0
        idPacket.append(2) // stereo
        appendUInt32LE(&idPacket, 44_100) // sample rate
        appendUInt32LE(&idPacket, 0) // max bitrate
        appendUInt32LE(&idPacket, 192_000) // nominal bitrate 192 kbps
        appendUInt32LE(&idPacket, 0) // min bitrate
        idPacket.append(0xB8) // blocksize
        idPacket.append(0x01) // framing bit

        // Packet 1: \x03vorbis comment header
        var commentPacket = Data([0x03])
        commentPacket.append(Data("vorbis".utf8))
        let vendor = Data("Xiph.Org libVorbis I 20200704".utf8)
        appendUInt32LE(&commentPacket, UInt32(vendor.count))
        commentPacket.append(vendor)
        let entries = [
            "TITLE=月光奏鸣曲",
            "ARTIST=贝多芬",
            "ALBUM=古典钢琴精选",
            "DATE=2024-05-01",
            "TRACKNUMBER=04/12"
        ]
        appendUInt32LE(&commentPacket, UInt32(entries.count))
        for entry in entries {
            let bytes = Data(entry.utf8)
            appendUInt32LE(&commentPacket, UInt32(bytes.count))
            commentPacket.append(bytes)
        }
        commentPacket.append(0x01) // framing bit

        // Page 2: audio EOS page with granule position = 44100 * 215 = 215.0 s
        let audioPayload = Data(repeating: 0xAB, count: 64)
        let page0 = makeVorbisOggPage(headerType: 0x02, granule: 0, serial: 0x4242, sequence: 0, packets: [idPacket])
        let page1 = makeVorbisOggPage(headerType: 0x00, granule: 0, serial: 0x4242, sequence: 1, packets: [commentPacket])
        let page2 = makeVorbisOggPage(headerType: 0x04, granule: 44_100 * 215, serial: 0x4242, sequence: 2, packets: [audioPayload])

        let oggURL = root.appendingPathComponent("moonlight.ogg")
        try (page0 + page1 + page2).write(to: oggURL)

        #expect(OggVorbisMetadataParser.isOggVorbisFile(oggURL) == true)
        #expect(OggOpusDecoder.isOggOpusFile(oggURL) == false)

        let meta = try #require(OggVorbisMetadataParser.inspect(fileURL: oggURL))
        #expect(meta.sampleRate == 44_100)
        #expect(meta.channels == 2)
        #expect(meta.nominalBitrateBps == 192_000)
        #expect(meta.title == "月光奏鸣曲")
        #expect(meta.artist == "贝多芬")
        #expect(meta.album == "古典钢琴精选")
        #expect(meta.year == "2024")
        #expect(meta.trackNumber == 4)
        #expect(abs((meta.durationSeconds ?? 0) - 215.0) < 0.001)
    }

    @Test("LosslessDecoderConfigStore persistence, cache cleanup, Format Catalog, and LocalLibraryManager DSD playback wiring")
    @MainActor
    func configStoreCatalogAndLocalLibraryDSDIntegration() async throws {
        // 1. Config store persistence & cache size/clear
        let suiteName = "com.hjz101.music.test.lossless.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = LosslessDecoderConfigStore(defaults: defaults)
        #expect(store.dsdOutputSampleRate == .hz88200)
        #expect(store.dsdGainBoostDB == 6.0)
        #expect(store.dsdSoftLimiterEnabled == true)

        store.dsdOutputSampleRate = .hz176400
        store.dsdGainBoostDB = 3.5
        store.dsdSoftLimiterEnabled = false

        let reloaded = LosslessDecoderConfigStore(defaults: defaults)
        #expect(reloaded.dsdOutputSampleRate == .hz176400)
        #expect(reloaded.dsdGainBoostDB == 3.5)
        #expect(reloaded.dsdSoftLimiterEnabled == false)

        let tempCache = FileManager.default.temporaryDirectory.appendingPathComponent("batchac-cache-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempCache, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempCache) }
        try Data(repeating: 0x55, count: 8192).write(to: tempCache.appendingPathComponent("sample.caf"))
        #expect(store.decodedDSDCacheBytes(in: tempCache) == 8192)
        #expect(store.decodedDSDCacheFileCount(in: tempCache) == 1)
        let freed = store.clearDecodedDSDCache(in: tempCache)
        #expect(freed == 8192)
        #expect(store.decodedDSDCacheBytes(in: tempCache) == 0)

        // 2. Format capability catalog covers all 3 tiers
        let tiers = Set(AudioFormatSupportDescriptor.catalog.map(\.tier))
        #expect(tiers == [.hardwareNative, .onDeviceSoftDecoded, .metadataAndServerTranscode])
        #expect(AudioFormatSupportDescriptor.catalog.contains(where: { $0.extensions.contains("dsf") && $0.tier == .onDeviceSoftDecoded }))

        // 3. LocalLibraryManager supports .dsf/.dff and decodes to cached .caf on resolveLocalMediaSource
        #expect(LocalLibraryManager.supportedExtensions.contains("dsf"))
        #expect(LocalLibraryManager.supportedExtensions.contains("dff"))

        let container = try ModelContainer(
            for: LocalTrackRecord.self, LocalFolderRecord.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("batchac-lib-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let dsfURL = root.appendingPathComponent("sacd_track.dsf")
        try makeSyntheticDSF(durationSeconds: 0.04, title: "星辰大海", artist: "交响乐团", album: "母带典藏").write(to: dsfURL)

        let manager = LocalLibraryManager(
            modelContext: container.mainContext,
            artworkDirectory: root.appendingPathComponent("art")
        )
        let track = try await manager.importFile(url: dsfURL)
        #expect(track.title == "星辰大海")
        #expect(track.artist == "交响乐团")
        #expect(track.album == "母带典藏")
        #expect((track.duration ?? 0) > 0.03)

        let resolved = try await manager.resolveLocalMediaSource(for: track)
        #expect(resolved.isLocalFile == true)
        #expect(resolved.url.pathExtension == "caf")
        #expect(resolved.quality == .hires)
        #expect(FileManager.default.fileExists(atPath: resolved.url.path))
        // Clean up generated cache entry in default Caches/DSDDecodedCAF
        try? FileManager.default.removeItem(at: resolved.url)
    }
}
