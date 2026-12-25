import AVFoundation
import CryptoKit
import Foundation
import Observation

// MARK: - Errors

public enum NativeLosslessDecoderError: Error, LocalizedError, Equatable, Sendable {
    case invalidDSFHeader(String)
    case invalidDFFHeader(String)
    case unsupportedDSDCompression(String)
    case unsupportedSampleRate(Int)
    case unsupportedChannelCount(Int)
    case emptyAudioData
    case audioFileCreationFailed(String)
    case invalidVorbisStream(String)

    public var errorDescription: String? {
        switch self {
        case .invalidDSFHeader(let detail):
            return "DSF 文件头解析失败：\(detail)"
        case .invalidDFFHeader(let detail):
            return "DSDIFF (.dff) 文件头解析失败：\(detail)"
        case .unsupportedDSDCompression(let codec):
            return "当前 DSD 文件使用 \(codec) 压缩编码，暂仅支持未压缩原始 DSD 音频流的端侧直解。"
        case .unsupportedSampleRate(let rate):
            return "不支持的 DSD 采样率（\(rate) Hz），需为 44.1 kHz 的 2 的幂次倍（DSD64/128/256/512）。"
        case .unsupportedChannelCount(let channels):
            return "不支持的 DSD 声道数（\(channels)）。"
        case .emptyAudioData:
            return "DSD 文件中不包含有效的音频采样数据。"
        case .audioFileCreationFailed(let detail):
            return "无法生成解码后的 CAF 缓存文件：\(detail)"
        case .invalidVorbisStream(let detail):
            return "Ogg Vorbis 流解析失败：\(detail)"
        }
    }
}

// MARK: - DSD Types & Options

public enum DSDContainerFormat: String, Codable, Equatable, Sendable {
    case dsf = "DSF"
    case dff = "DSDIFF"
}

public enum DSDRateTier: String, Codable, Equatable, Sendable {
    case dsd64 = "DSD64"
    case dsd128 = "DSD128"
    case dsd256 = "DSD256"
    case dsd512 = "DSD512"
    case custom = "DSD"

    public static func from(sampleRate: Int) -> DSDRateTier {
        switch sampleRate {
        case 2_822_400: return .dsd64
        case 5_644_800: return .dsd128
        case 11_289_600: return .dsd256
        case 22_579_200: return .dsd512
        default: return .custom
        }
    }
}

public enum DSDTargetSampleRate: Int, Codable, CaseIterable, Identifiable, Sendable {
    case hz44100 = 44_100
    case hz88200 = 88_200
    case hz176400 = 176_400

    public var id: Int { rawValue }

    public var shortLabel: String {
        switch self {
        case .hz44100: return "44.1 kHz"
        case .hz88200: return "88.2 kHz"
        case .hz176400: return "176.4 kHz"
        }
    }

    public var displayName: String {
        switch self {
        case .hz44100: return "44.1 kHz（省空间）"
        case .hz88200: return "88.2 kHz（推荐 2×）"
        case .hz176400: return "176.4 kHz（Hi-Res 4×）"
        }
    }
}

public struct NativeDSDDecodeOptions: Equatable, Sendable {
    public let targetSampleRate: DSDTargetSampleRate
    public let gainBoostDB: Double
    public let softLimiterEnabled: Bool

    public init(
        targetSampleRate: DSDTargetSampleRate = .hz88200,
        gainBoostDB: Double = 6.0,
        softLimiterEnabled: Bool = true
    ) {
        self.targetSampleRate = targetSampleRate
        self.gainBoostDB = min(6.0, max(0.0, gainBoostDB))
        self.softLimiterEnabled = softLimiterEnabled
    }
}

public struct NativeDSDMetadata: Equatable, Sendable {
    public let container: DSDContainerFormat
    public let rateTier: DSDRateTier
    public let sampleRate: Int
    public let channels: Int
    public let bitsPerSample: Int
    public let lsbFirst: Bool
    public let sampleCountPerChannel: UInt64
    public let blockSizePerChannel: Int
    public let audioDataOffset: UInt64
    public let audioDataLength: UInt64
    public let compressionType: String
    public let durationSeconds: Double
    public let title: String?
    public let artist: String?
    public let album: String?
    public let year: String?
    public let trackNumber: Int?
    public let artworkData: Data?

    public var formatDisplayName: String {
        "\(rateTier.rawValue) (\(container.rawValue))"
    }

    public var isUncompressedDSD: Bool {
        compressionType.trimmingCharacters(in: .whitespaces).uppercased() == "DSD"
    }

    public init(
        container: DSDContainerFormat,
        rateTier: DSDRateTier,
        sampleRate: Int,
        channels: Int,
        bitsPerSample: Int,
        lsbFirst: Bool,
        sampleCountPerChannel: UInt64,
        blockSizePerChannel: Int,
        audioDataOffset: UInt64,
        audioDataLength: UInt64,
        compressionType: String = "DSD ",
        durationSeconds: Double,
        title: String? = nil,
        artist: String? = nil,
        album: String? = nil,
        year: String? = nil,
        trackNumber: Int? = nil,
        artworkData: Data? = nil
    ) {
        self.container = container
        self.rateTier = rateTier
        self.sampleRate = sampleRate
        self.channels = channels
        self.bitsPerSample = bitsPerSample
        self.lsbFirst = lsbFirst
        self.sampleCountPerChannel = sampleCountPerChannel
        self.blockSizePerChannel = blockSizePerChannel
        self.audioDataOffset = audioDataOffset
        self.audioDataLength = audioDataLength
        self.compressionType = compressionType
        self.durationSeconds = durationSeconds
        self.title = title
        self.artist = artist
        self.album = album
        self.year = year
        self.trackNumber = trackNumber
        self.artworkData = artworkData
    }
}

// MARK: - Native DSD64 / DSD128 / DSD256 Decoder

public enum NativeDSDDecoder {
    public static let dsdExtensions: Set<String> = ["dsf", "dff"]

    /// Neutral alternating bit pattern (equal 1s and 0s -> zero DC offset) for FIR pre-roll history.
    private static let dsdSilenceByte: UInt8 = 0x69

    public static func isDSDExtension(_ ext: String) -> Bool {
        dsdExtensions.contains(ext.lowercased())
    }

    public static func defaultCacheDirectory() -> URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return caches.appendingPathComponent("DSDDecodedCAF", isDirectory: true)
    }

    // MARK: - Header & Tag Inspection

    public static func inspectDSD(fileURL: URL) -> NativeDSDMetadata? {
        guard let handle = try? FileHandle(forReadingFrom: fileURL) else { return nil }
        defer { try? handle.close() }

        let fileSize: UInt64 = (try? handle.seekToEnd()) ?? 0
        guard fileSize >= 28 else { return nil }
        try? handle.seek(toOffset: 0)
        guard let magic = try? handle.read(upToCount: 4), magic.count == 4 else { return nil }

        if magic == Data("DSD ".utf8) {
            return try? parseDSF(handle: handle, fileSize: fileSize)
        } else if magic == Data("FRM8".utf8) {
            return try? parseDFF(handle: handle, fileSize: fileSize)
        }
        return nil
    }

    public static func inspectDSD(data: Data, fileExtension: String) -> NativeDSDMetadata? {
        guard data.count >= 28 else { return nil }
        let magic = data.prefix(4)
        if magic == Data("DSD ".utf8) || fileExtension.lowercased() == "dsf" {
            return try? parseDSFData(data)
        } else if magic == Data("FRM8".utf8) || fileExtension.lowercased() == "dff" {
            return try? parseDFFData(data)
        }
        return nil
    }

    // MARK: - Async & Sync Decoding to Cached CAF

    /// Decodes a `.dsf` or `.dff` 1-bit PDM stream into a playable 32-bit float Linear PCM `.caf` file cached under `Caches/DSDDecodedCAF/`.
    public static func decodeToCachedCAF(
        sourceURL: URL,
        options: NativeDSDDecodeOptions = .init(),
        cacheDirectory: URL? = nil
    ) async throws -> URL {
        try await Task.detached(priority: .userInitiated) {
            try decodeToCachedCAFSync(sourceURL: sourceURL, options: options, cacheDirectory: cacheDirectory)
        }.value
    }

    /// Synchronous variant used by synchronous local media source resolution paths.
    public static func decodeToCachedCAFSync(
        sourceURL: URL,
        options: NativeDSDDecodeOptions = .init(),
        cacheDirectory: URL? = nil
    ) throws -> URL {
        let baseCacheDir = cacheDirectory ?? defaultCacheDirectory()
        try FileManager.default.createDirectory(at: baseCacheDir, withIntermediateDirectories: true)

        let cacheKey = makeCacheKey(for: sourceURL, options: options)
        let destinationURL = baseCacheDir.appendingPathComponent("\(cacheKey).caf")
        if FileManager.default.fileExists(atPath: destinationURL.path),
           let size = (try? destinationURL.resourceValues(forKeys: [.fileSizeKey]))?.fileSize,
           size > 4096 {
            return destinationURL
        }

        guard let handle = try? FileHandle(forReadingFrom: sourceURL) else {
            throw NativeLosslessDecoderError.invalidDSFHeader("无法打开源文件进行读取")
        }
        defer { try? handle.close() }

        let fileSize = (try? handle.seekToEnd()) ?? 0
        try handle.seek(toOffset: 0)
        guard let magic = try handle.read(upToCount: 4), magic.count == 4 else {
            throw NativeLosslessDecoderError.invalidDSFHeader("文件长度不足")
        }

        let metadata: NativeDSDMetadata
        if magic == Data("DSD ".utf8) {
            metadata = try parseDSF(handle: handle, fileSize: fileSize)
        } else if magic == Data("FRM8".utf8) {
            metadata = try parseDFF(handle: handle, fileSize: fileSize)
        } else {
            throw NativeLosslessDecoderError.invalidDSFHeader("文件头标识既非 DSF ('DSD ') 也非 DSDIFF ('FRM8')")
        }

        guard metadata.isUncompressedDSD else {
            throw NativeLosslessDecoderError.unsupportedDSDCompression(
                metadata.compressionType.trimmingCharacters(in: .whitespaces)
            )
        }
        guard metadata.channels >= 1 && metadata.channels <= 6 else {
            throw NativeLosslessDecoderError.unsupportedChannelCount(metadata.channels)
        }
        guard metadata.audioDataLength > 0 && metadata.sampleCountPerChannel > 0 else {
            throw NativeLosslessDecoderError.emptyAudioData
        }

        let targetRate = options.targetSampleRate.rawValue
        guard metadata.sampleRate >= targetRate,
              metadata.sampleRate % targetRate == 0 else {
            throw NativeLosslessDecoderError.unsupportedSampleRate(metadata.sampleRate)
        }
        let decimationRatio = metadata.sampleRate / targetRate
        guard decimationRatio >= 8 && decimationRatio % 8 == 0 else {
            throw NativeLosslessDecoderError.unsupportedSampleRate(metadata.sampleRate)
        }

        let tempURL = baseCacheDir.appendingPathComponent("\(cacheKey)-\(UUID().uuidString).tmp.caf")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        try decodeStream(
            handle: handle,
            metadata: metadata,
            decimationRatio: decimationRatio,
            options: options,
            outputURL: tempURL
        )

        if FileManager.default.fileExists(atPath: destinationURL.path) {
            try? FileManager.default.removeItem(at: destinationURL)
        }
        try FileManager.default.moveItem(at: tempURL, to: destinationURL)
        return destinationURL
    }

    // MARK: - 64-Tap Blackman-Harris Windowed-Sinc FIR + 8x256 Byte LUT Engine

    /// Precomputes 8 lookup tables (each 256 Floats) representing a 64-tap Blackman-Harris
    /// windowed-sinc low-pass FIR kernel applied to 1-bit bipolar PDM bytes (`0 -> -1`, `1 -> +1`).
    internal static func buildBlackmanHarrisLUTs(
        dsdSampleRate: Int,
        targetSampleRate: Int,
        lsbFirst: Bool
    ) -> [Float] {
        let tapCount = 64
        let halfOrder = Double(tapCount - 1) / 2.0
        // Set low-pass cutoff gently below target Nyquist to preserve audible high frequencies
        // while letting the Blackman-Harris window crush ultrasonic DSD noise (>100 kHz).
        let cutoffHz = min(Double(targetSampleRate) * 0.45, 28_000.0)
        let fcNorm = cutoffHz / Double(dsdSampleRate)

        var taps = [Double](repeating: 0, count: tapCount)
        var tapSum = 0.0
        for n in 0..<tapCount {
            let x = Double(n) - halfOrder
            let sinc: Double
            if abs(x) < 1e-12 {
                sinc = 2.0 * fcNorm
            } else {
                sinc = sin(2.0 * .pi * fcNorm * x) / (.pi * x)
            }
            // 4-term Blackman-Harris window (-92 dB stopband attenuation)
            let phase = 2.0 * .pi * Double(n) / Double(tapCount - 1)
            let window = 0.35875
                - 0.48829 * cos(phase)
                + 0.14128 * cos(2.0 * phase)
                - 0.01168 * cos(3.0 * phase)
            let value = sinc * window
            taps[n] = value
            tapSum += value
        }

        // Normalize for exact unity DC gain
        if abs(tapSum) > 1e-12 {
            let inv = 1.0 / tapSum
            for n in 0..<tapCount {
                taps[n] *= inv
            }
        }

        // Flatten 8 LUTs x 256 entries = 2048 Floats for cache-friendly hot-loop indexing
        var flatLUT = [Float](repeating: 0, count: 8 * 256)
        for byteIdx in 0..<8 {
            let baseOffset = byteIdx * 256
            let tapBase = byteIdx * 8
            for byteVal in 0..<256 {
                var acc = 0.0
                for bit in 0..<8 {
                    let isOne: Bool
                    if lsbFirst {
                        isOne = ((byteVal >> bit) & 1) != 0
                    } else {
                        isOne = ((byteVal >> (7 - bit)) & 1) != 0
                    }
                    acc += (isOne ? 1.0 : -1.0) * taps[tapBase + bit]
                }
                flatLUT[baseOffset + byteVal] = Float(acc)
            }
        }
        return flatLUT
    }

    @inline(__always)
    private static func applyGainAndSoftLimit(
        _ raw: Float,
        linearGain: Float,
        softLimiterEnabled: Bool
    ) -> Float {
        let scaled = raw * linearGain
        guard scaled.isFinite else { return 0 }
        if softLimiterEnabled {
            let threshold: Float = 0.98
            let absVal = abs(scaled)
            if absVal > threshold {
                let headroom: Float = 1.0 - threshold
                let limited = threshold + headroom * tanhf((absVal - threshold) / headroom)
                return scaled >= 0 ? limited : -limited
            }
            return scaled
        }
        return max(-1.0, min(1.0, scaled))
    }

    /// Evaluates the 64-tap FIR filter over an 8-byte circular window starting at `oldestIndex`.
    @inline(__always)
    private static func evaluateLUT8(
        window: UnsafePointer<UInt8>,
        oldestIndex: Int,
        lut: UnsafePointer<Float>
    ) -> Float {
        let b0 = Int(window[oldestIndex & 7])
        let b1 = Int(window[(oldestIndex + 1) & 7])
        let b2 = Int(window[(oldestIndex + 2) & 7])
        let b3 = Int(window[(oldestIndex + 3) & 7])
        let b4 = Int(window[(oldestIndex + 4) & 7])
        let b5 = Int(window[(oldestIndex + 5) & 7])
        let b6 = Int(window[(oldestIndex + 6) & 7])
        let b7 = Int(window[(oldestIndex + 7) & 7])

        return lut[b0]
            + lut[256 + b1]
            + lut[512 + b2]
            + lut[768 + b3]
            + lut[1024 + b4]
            + lut[1280 + b5]
            + lut[1536 + b6]
            + lut[1792 + b7]
    }

    private static func decodeStream(
        handle: FileHandle,
        metadata: NativeDSDMetadata,
        decimationRatio: Int,
        options: NativeDSDDecodeOptions,
        outputURL: URL
    ) throws {
        let channels = metadata.channels
        let targetRate = options.targetSampleRate.rawValue
        let strideBytes = decimationRatio / 8 // 2 (16:1), 4 (32:1), 8 (64:1), 16 (128:1), 32 (256:1)
        let subSteps = max(1, strideBytes / 8)
        let stepBytes = strideBytes / subSteps // <= 8 bytes per FIR evaluation
        let invSubSteps = 1.0 / Float(subSteps)

        let lut = buildBlackmanHarrisLUTs(
            dsdSampleRate: metadata.sampleRate,
            targetSampleRate: targetRate,
            lsbFirst: metadata.lsbFirst
        )
        let linearGain = Float(pow(10.0, options.gainBoostDB / 20.0))
        let softLimiterEnabled = options.softLimiterEnabled

        let expectedOutputFrames = Int(metadata.sampleCountPerChannel / UInt64(decimationRatio))
        guard expectedOutputFrames > 0 else {
            throw NativeLosslessDecoderError.emptyAudioData
        }

        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: Double(targetRate),
            AVNumberOfChannelsKey: channels,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ]

        let audioFile: AVAudioFile
        do {
            audioFile = try AVAudioFile(
                forWriting: outputURL,
                settings: settings,
                commonFormat: .pcmFormatFloat32,
                interleaved: false
            )
        } catch {
            throw NativeLosslessDecoderError.audioFileCreationFailed(error.localizedDescription)
        }

        let chunkFrameCapacity: AVAudioFrameCount = 4096
        guard let pcmBuffer = AVAudioPCMBuffer(
            pcmFormat: audioFile.processingFormat,
            frameCapacity: chunkFrameCapacity
        ), let channelData = pcmBuffer.floatChannelData else {
            throw NativeLosslessDecoderError.audioFileCreationFailed("无法分配 PCM 输出缓冲区")
        }

        // Per-channel 8-byte circular FIR history windows, pre-filled with neutral DSD silence.
        var windows = [UInt8](repeating: dsdSilenceByte, count: channels * 8)
        var writeHeads = [Int](repeating: 0, count: channels)
        var subAccum = [Float](repeating: 0, count: channels)
        var subStepCount = [Int](repeating: 0, count: channels)
        var stepByteCounter = [Int](repeating: 0, count: channels)

        var framesInBuffer = 0
        var totalFramesWritten = 0

        func flushBufferIfNeeded(force: Bool = false) throws {
            guard framesInBuffer > 0 && (force || framesInBuffer >= Int(chunkFrameCapacity)) else {
                return
            }
            pcmBuffer.frameLength = AVAudioFrameCount(framesInBuffer)
            try audioFile.write(from: pcmBuffer)
            totalFramesWritten += framesInBuffer
            framesInBuffer = 0
        }

        try handle.seek(toOffset: metadata.audioDataOffset)
        var remainingBytes = metadata.audioDataLength

        try lut.withUnsafeBufferPointer { lutBuf in
            guard let lutPtr = lutBuf.baseAddress else { return }

            switch metadata.container {
            case .dsf:
                let blockSize = max(1, metadata.blockSizePerChannel)
                let superBlockSize = blockSize * channels

                while remainingBytes > 0 && totalFramesWritten + framesInBuffer < expectedOutputFrames {
                    let toRead = Int(min(UInt64(superBlockSize), remainingBytes))
                    guard let chunk = try handle.read(upToCount: toRead), !chunk.isEmpty else {
                        break
                    }
                    remainingBytes -= UInt64(chunk.count)
                    let actualBlockSize = chunk.count / channels
                    guard actualBlockSize > 0 else { break }

                    try chunk.withUnsafeBytes { rawBuf in
                        guard let base = rawBuf.bindMemory(to: UInt8.self).baseAddress else { return }
                        try windows.withUnsafeMutableBufferPointer { winBuf in
                            guard let winPtr = winBuf.baseAddress else { return }
                            // Advance all channels in lockstep byte-by-byte across the block so PCM frames stay aligned.
                            for byteOffset in 0..<actualBlockSize {
                                var producedFrame = false
                                for ch in 0..<channels {
                                    let byteVal = base[ch * actualBlockSize + byteOffset]
                                    let winBase = ch * 8
                                    let head = writeHeads[ch]
                                    winPtr[winBase + head] = byteVal
                                    let nextHead = (head + 1) & 7
                                    writeHeads[ch] = nextHead

                                    stepByteCounter[ch] += 1
                                    if stepByteCounter[ch] == stepBytes {
                                        stepByteCounter[ch] = 0
                                        let firVal = evaluateLUT8(
                                            window: winPtr.advanced(by: winBase),
                                            oldestIndex: nextHead,
                                            lut: lutPtr
                                        )
                                        subAccum[ch] += firVal
                                        subStepCount[ch] += 1
                                        if subStepCount[ch] == subSteps {
                                            let avg = subAccum[ch] * invSubSteps
                                            subAccum[ch] = 0
                                            subStepCount[ch] = 0
                                            channelData[ch][framesInBuffer] = applyGainAndSoftLimit(
                                                avg,
                                                linearGain: linearGain,
                                                softLimiterEnabled: softLimiterEnabled
                                            )
                                            if ch == channels - 1 {
                                                producedFrame = true
                                            }
                                        }
                                    }
                                }
                                if producedFrame {
                                    framesInBuffer += 1
                                    if totalFramesWritten + framesInBuffer >= expectedOutputFrames {
                                        break
                                    }
                                    if framesInBuffer >= Int(chunkFrameCapacity) {
                                        try flushBufferIfNeeded(force: true)
                                    }
                                }
                            }
                        }
                    }
                }

            case .dff:
                // DSDIFF stores audio bytes interleaved by channel: [ch0][ch1]...[ch0][ch1]...
                let readBytesTarget = channels * 8192
                while remainingBytes > 0 && totalFramesWritten + framesInBuffer < expectedOutputFrames {
                    let toRead = Int(min(UInt64(readBytesTarget), remainingBytes))
                    let alignedRead = (toRead / channels) * channels
                    guard alignedRead > 0 else { break }
                    guard let chunk = try handle.read(upToCount: alignedRead), !chunk.isEmpty else {
                        break
                    }
                    remainingBytes -= UInt64(chunk.count)
                    let byteFrames = chunk.count / channels
                    guard byteFrames > 0 else { break }

                    try chunk.withUnsafeBytes { rawBuf in
                        guard let base = rawBuf.bindMemory(to: UInt8.self).baseAddress else { return }
                        try windows.withUnsafeMutableBufferPointer { winBuf in
                            guard let winPtr = winBuf.baseAddress else { return }
                            for idx in 0..<byteFrames {
                                var producedFrame = false
                                let frameBase = idx * channels
                                for ch in 0..<channels {
                                    let byteVal = base[frameBase + ch]
                                    let winBase = ch * 8
                                    let head = writeHeads[ch]
                                    winPtr[winBase + head] = byteVal
                                    let nextHead = (head + 1) & 7
                                    writeHeads[ch] = nextHead

                                    stepByteCounter[ch] += 1
                                    if stepByteCounter[ch] == stepBytes {
                                        stepByteCounter[ch] = 0
                                        let firVal = evaluateLUT8(
                                            window: winPtr.advanced(by: winBase),
                                            oldestIndex: nextHead,
                                            lut: lutPtr
                                        )
                                        subAccum[ch] += firVal
                                        subStepCount[ch] += 1
                                        if subStepCount[ch] == subSteps {
                                            let avg = subAccum[ch] * invSubSteps
                                            subAccum[ch] = 0
                                            subStepCount[ch] = 0
                                            channelData[ch][framesInBuffer] = applyGainAndSoftLimit(
                                                avg,
                                                linearGain: linearGain,
                                                softLimiterEnabled: softLimiterEnabled
                                            )
                                            if ch == channels - 1 {
                                                producedFrame = true
                                            }
                                        }
                                    }
                                }
                                if producedFrame {
                                    framesInBuffer += 1
                                    if totalFramesWritten + framesInBuffer >= expectedOutputFrames {
                                        break
                                    }
                                    if framesInBuffer >= Int(chunkFrameCapacity) {
                                        try flushBufferIfNeeded(force: true)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }

        try flushBufferIfNeeded(force: true)
        guard totalFramesWritten > 0 else {
            throw NativeLosslessDecoderError.emptyAudioData
        }
    }

    // MARK: - Sony DSF Parser

    private static func parseDSF(handle: FileHandle, fileSize: UInt64) throws -> NativeDSDMetadata {
        try handle.seek(toOffset: 0)
        guard let header = try handle.read(upToCount: 92), header.count >= 92 else {
            throw NativeLosslessDecoderError.invalidDSFHeader("DSF 头部小于 92 字节")
        }
        guard header[0..<4] == Data("DSD ".utf8) else {
            throw NativeLosslessDecoderError.invalidDSFHeader("缺少 'DSD ' chunk 标识")
        }

        let dsdChunkSize = readUInt64LE(header, at: 4)
        guard dsdChunkSize == 28 else {
            throw NativeLosslessDecoderError.invalidDSFHeader("DSD chunk 大小异常（\(dsdChunkSize)）")
        }
        let metadataOffset = readUInt64LE(header, at: 20)

        let fmtOffset = Int(dsdChunkSize)
        guard header[fmtOffset..<(fmtOffset + 4)] == Data("fmt ".utf8) else {
            throw NativeLosslessDecoderError.invalidDSFHeader("缺少 'fmt ' chunk 标识")
        }
        let fmtChunkSize = readUInt64LE(header, at: fmtOffset + 4)
        guard fmtChunkSize >= 52 else {
            throw NativeLosslessDecoderError.invalidDSFHeader("fmt chunk 大小异常（\(fmtChunkSize)）")
        }

        let formatVersion = readUInt32LE(header, at: fmtOffset + 12)
        let formatID = readUInt32LE(header, at: fmtOffset + 16)
        guard formatVersion == 1 && formatID == 0 else {
            throw NativeLosslessDecoderError.invalidDSFHeader("不支持的 DSF 格式版本（v\(formatVersion), id=\(formatID)）")
        }

        let channels = Int(readUInt32LE(header, at: fmtOffset + 24))
        let sampleRate = Int(readUInt32LE(header, at: fmtOffset + 28))
        let bitsPerSample = Int(readUInt32LE(header, at: fmtOffset + 32))
        let sampleCount = readUInt64LE(header, at: fmtOffset + 36)
        let blockSizePerChannel = Int(readUInt32LE(header, at: fmtOffset + 44))

        guard channels >= 1 && channels <= 6 else {
            throw NativeLosslessDecoderError.unsupportedChannelCount(channels)
        }
        guard sampleRate > 0 else {
            throw NativeLosslessDecoderError.unsupportedSampleRate(sampleRate)
        }
        guard bitsPerSample == 1 || bitsPerSample == 8 else {
            throw NativeLosslessDecoderError.invalidDSFHeader("不支持的位序定义 bitsPerSample=\(bitsPerSample)")
        }
        guard blockSizePerChannel > 0 else {
            throw NativeLosslessDecoderError.invalidDSFHeader("blockSizePerChannel 无效")
        }

        let dataChunkOffset = dsdChunkSize + fmtChunkSize
        guard dataChunkOffset + 12 <= fileSize else {
            throw NativeLosslessDecoderError.invalidDSFHeader("缺少 'data' chunk")
        }
        try handle.seek(toOffset: dataChunkOffset)
        guard let dataHeader = try handle.read(upToCount: 12),
              dataHeader.count == 12,
              dataHeader[0..<4] == Data("data".utf8) else {
            throw NativeLosslessDecoderError.invalidDSFHeader("无法定位有效的 'data' chunk")
        }
        let declaredDataChunkSize = readUInt64LE(dataHeader, at: 4)
        let audioDataOffset = dataChunkOffset + 12
        let declaredPayload = declaredDataChunkSize >= 12 ? (declaredDataChunkSize - 12) : 0
        let maxAvailable: UInt64
        if metadataOffset > audioDataOffset && metadataOffset <= fileSize {
            maxAvailable = metadataOffset - audioDataOffset
        } else {
            maxAvailable = fileSize - audioDataOffset
        }
        let audioDataLength = declaredPayload > 0 ? min(declaredPayload, maxAvailable) : maxAvailable

        var id3Tags: ParsedID3v2Tag?
        if metadataOffset > 0 && metadataOffset < fileSize {
            let tagRemaining = Int(min(fileSize - metadataOffset, 16 * 1024 * 1024))
            if tagRemaining >= 10 {
                try? handle.seek(toOffset: metadataOffset)
                if let tagData = try? handle.read(upToCount: tagRemaining) {
                    id3Tags = parseID3v2(data: tagData)
                }
            }
        }

        let duration = Double(sampleCount) / Double(sampleRate)
        return NativeDSDMetadata(
            container: .dsf,
            rateTier: DSDRateTier.from(sampleRate: sampleRate),
            sampleRate: sampleRate,
            channels: channels,
            bitsPerSample: bitsPerSample,
            lsbFirst: bitsPerSample == 1,
            sampleCountPerChannel: sampleCount,
            blockSizePerChannel: blockSizePerChannel,
            audioDataOffset: audioDataOffset,
            audioDataLength: audioDataLength,
            compressionType: "DSD ",
            durationSeconds: duration,
            title: id3Tags?.title,
            artist: id3Tags?.artist,
            album: id3Tags?.album,
            year: id3Tags?.year,
            trackNumber: id3Tags?.trackNumber,
            artworkData: id3Tags?.artworkData
        )
    }

    private static func parseDSFData(_ data: Data) throws -> NativeDSDMetadata {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("dsf-inspect-\(UUID().uuidString).dsf")
        try data.write(to: tmp)
        defer { try? FileManager.default.removeItem(at: tmp) }
        guard let handle = try? FileHandle(forReadingFrom: tmp) else {
            throw NativeLosslessDecoderError.invalidDSFHeader("无法读取内存数据")
        }
        defer { try? handle.close() }
        return try parseDSF(handle: handle, fileSize: UInt64(data.count))
    }

    // MARK: - Philips DSDIFF (.dff) Parser

    private static func parseDFF(handle: FileHandle, fileSize: UInt64) throws -> NativeDSDMetadata {
        try handle.seek(toOffset: 0)
        guard let frmHeader = try handle.read(upToCount: 16), frmHeader.count == 16 else {
            throw NativeLosslessDecoderError.invalidDFFHeader("DSDIFF 文件头小于 16 字节")
        }
        guard frmHeader[0..<4] == Data("FRM8".utf8),
              frmHeader[12..<16] == Data("DSD ".utf8) else {
            throw NativeLosslessDecoderError.invalidDFFHeader("缺少 'FRM8'/'DSD ' 容器标识")
        }

        var sampleRate: Int?
        var channels: Int?
        var compression = "DSD "
        var audioOffset: UInt64 = 0
        var audioLength: UInt64 = 0
        var diinTitle: String?
        var diinArtist: String?
        var id3Tags: ParsedID3v2Tag?

        var offset: UInt64 = 16
        while offset + 12 <= fileSize {
            try handle.seek(toOffset: offset)
            guard let chunkHeader = try handle.read(upToCount: 12), chunkHeader.count == 12 else {
                break
            }
            let chunkID = String(data: chunkHeader[0..<4], encoding: .ascii) ?? ""
            let chunkSize = readUInt64BE(chunkHeader, at: 4)
            let payloadStart = offset + 12
            let paddedSize = chunkSize + (chunkSize & 1)
            let nextOffset = payloadStart + paddedSize

            switch chunkID {
            case "PROP":
                let propLen = Int(min(chunkSize, 65_536))
                if let propData = try handle.read(upToCount: propLen), propData.count >= 4,
                   propData[0..<4] == Data("SND ".utf8) {
                    var p = 4
                    while p + 12 <= propData.count {
                        let subID = String(data: propData[p..<(p + 4)], encoding: .ascii) ?? ""
                        let subSize = Int(readUInt64BE(propData, at: p + 4))
                        let subStart = p + 12
                        guard subSize >= 0 && subStart + subSize <= propData.count else { break }
                        switch subID {
                        case "FS  ":
                            if subSize >= 4 {
                                sampleRate = Int(readUInt32BE(propData, at: subStart))
                            }
                        case "CHNL":
                            if subSize >= 2 {
                                channels = Int(readUInt16BE(propData, at: subStart))
                            }
                        case "CMPR":
                            if subSize >= 4 {
                                compression = String(data: propData[subStart..<(subStart + 4)], encoding: .ascii) ?? "DSD "
                            }
                        default:
                            break
                        }
                        p = subStart + subSize + (subSize & 1)
                    }
                }

            case "DSD ":
                audioOffset = payloadStart
                audioLength = min(chunkSize, fileSize > payloadStart ? fileSize - payloadStart : 0)

            case "DST ":
                if compression.trimmingCharacters(in: .whitespaces).isEmpty || compression == "DSD " {
                    compression = "DST "
                }
                audioOffset = payloadStart
                audioLength = min(chunkSize, fileSize > payloadStart ? fileSize - payloadStart : 0)

            case "DIIN":
                let diinLen = Int(min(chunkSize, 65_536))
                if let diinData = try handle.read(upToCount: diinLen) {
                    var p = 0
                    while p + 12 <= diinData.count {
                        let subID = String(data: diinData[p..<(p + 4)], encoding: .ascii) ?? ""
                        let subSize = Int(readUInt64BE(diinData, at: p + 4))
                        let subStart = p + 12
                        guard subSize >= 4 && subStart + subSize <= diinData.count else { break }
                        let strLen = Int(readUInt32BE(diinData, at: subStart))
                        let textStart = subStart + 4
                        if strLen > 0 && textStart + strLen <= subStart + subSize {
                            let text = String(data: diinData[textStart..<(textStart + strLen)], encoding: .utf8)?
                                .trimmingCharacters(in: .whitespacesAndNewlines)
                            if let text, !text.isEmpty {
                                if subID == "DITI" { diinTitle = text }
                                if subID == "DIAR" { diinArtist = text }
                            }
                        }
                        p = subStart + subSize + (subSize & 1)
                    }
                }

            case "ID3 ":
                let id3Len = Int(min(chunkSize, 16 * 1024 * 1024))
                if id3Len >= 10, let id3Data = try handle.read(upToCount: id3Len) {
                    id3Tags = parseID3v2(data: id3Data)
                }

            default:
                break
            }

            if nextOffset <= offset || nextOffset > fileSize {
                break
            }
            offset = nextOffset
        }

        guard let fs = sampleRate, fs > 0 else {
            throw NativeLosslessDecoderError.invalidDFFHeader("PROP 中缺少有效的 FS 采样率")
        }
        guard let ch = channels, ch >= 1 && ch <= 6 else {
            throw NativeLosslessDecoderError.invalidDFFHeader("PROP 中缺少有效的 CHNL 声道信息")
        }

        let sampleCountPerChannel = (audioLength / UInt64(ch)) * 8
        let duration = Double(sampleCountPerChannel) / Double(fs)

        return NativeDSDMetadata(
            container: .dff,
            rateTier: DSDRateTier.from(sampleRate: fs),
            sampleRate: fs,
            channels: ch,
            bitsPerSample: 8,
            lsbFirst: false,
            sampleCountPerChannel: sampleCountPerChannel,
            blockSizePerChannel: 1,
            audioDataOffset: audioOffset,
            audioDataLength: audioLength,
            compressionType: compression,
            durationSeconds: duration,
            title: id3Tags?.title ?? diinTitle,
            artist: id3Tags?.artist ?? diinArtist,
            album: id3Tags?.album,
            year: id3Tags?.year,
            trackNumber: id3Tags?.trackNumber,
            artworkData: id3Tags?.artworkData
        )
    }

    private static func parseDFFData(_ data: Data) throws -> NativeDSDMetadata {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("dff-inspect-\(UUID().uuidString).dff")
        try data.write(to: tmp)
        defer { try? FileManager.default.removeItem(at: tmp) }
        guard let handle = try? FileHandle(forReadingFrom: tmp) else {
            throw NativeLosslessDecoderError.invalidDFFHeader("无法读取内存数据")
        }
        defer { try? handle.close() }
        return try parseDFF(handle: handle, fileSize: UInt64(data.count))
    }

    // MARK: - Embedded ID3v2 Tag Parser

    private struct ParsedID3v2Tag {
        var title: String?
        var artist: String?
        var album: String?
        var year: String?
        var trackNumber: Int?
        var artworkData: Data?
    }

    private static func parseID3v2(data: Data) -> ParsedID3v2Tag? {
        guard data.count >= 10,
              data[0] == 0x49, data[1] == 0x44, data[2] == 0x33 else { // "ID3"
            return nil
        }
        let majorVersion = data[3]
        guard majorVersion == 3 || majorVersion == 4 || majorVersion == 2 else {
            return nil
        }
        let flags = data[5]
        let tagSize = readSyncSafeUInt32(data, at: 6)
        let tagEnd = min(data.count, 10 + Int(tagSize))

        var cursor = 10
        // Skip extended header if present (bit 6)
        if (flags & 0x40) != 0 && cursor + 4 <= tagEnd {
            let extSize = majorVersion == 4
                ? Int(readSyncSafeUInt32(data, at: cursor))
                : Int(readUInt32BE(data, at: cursor)) + 4
            cursor += max(4, extSize)
        }

        var result = ParsedID3v2Tag()

        if majorVersion == 2 {
            while cursor + 6 <= tagEnd {
                if data[cursor] == 0 { break }
                let frameID = String(data: data[cursor..<(cursor + 3)], encoding: .ascii) ?? ""
                let frameSize = (Int(data[cursor + 3]) << 16) | (Int(data[cursor + 4]) << 8) | Int(data[cursor + 5])
                cursor += 6
                guard frameSize > 0 && cursor + frameSize <= tagEnd else { break }
                let payload = data[cursor..<(cursor + frameSize)]
                cursor += frameSize
                switch frameID {
                case "TT2": result.title = decodeID3TextFrame(payload)
                case "TP1": result.artist = decodeID3TextFrame(payload)
                case "TAL": result.album = decodeID3TextFrame(payload)
                case "TYE": result.year = decodeID3TextFrame(payload).map { String($0.prefix(4)) }
                case "TRK":
                    if let raw = decodeID3TextFrame(payload),
                       let num = Int(raw.split(separator: "/").first.map(String.init) ?? raw) {
                        result.trackNumber = num
                    }
                default: break
                }
            }
            return result
        }

        while cursor + 10 <= tagEnd {
            if data[cursor] == 0 { break }
            let frameID = String(data: data[cursor..<(cursor + 4)], encoding: .ascii) ?? ""
            let frameSize: Int
            if majorVersion == 4 {
                frameSize = Int(readSyncSafeUInt32(data, at: cursor + 4))
            } else {
                frameSize = Int(readUInt32BE(data, at: cursor + 4))
            }
            cursor += 10
            guard frameSize > 0 && cursor + frameSize <= tagEnd else { break }
            let payload = data[cursor..<(cursor + frameSize)]
            cursor += frameSize

            switch frameID {
            case "TIT2":
                result.title = decodeID3TextFrame(payload)
            case "TPE1":
                result.artist = decodeID3TextFrame(payload)
            case "TALB":
                result.album = decodeID3TextFrame(payload)
            case "TYER", "TDRC":
                if result.year == nil, let raw = decodeID3TextFrame(payload) {
                    result.year = String(raw.prefix(4))
                }
            case "TRCK":
                if let raw = decodeID3TextFrame(payload),
                   let num = Int(raw.split(separator: "/").first.map(String.init) ?? raw) {
                    result.trackNumber = num
                }
            case "APIC":
                if result.artworkData == nil {
                    result.artworkData = decodeID3APICFrame(payload)
                }
            default:
                break
            }
        }
        return result
    }

    private static func decodeID3TextFrame(_ payload: Data) -> String? {
        guard let encodingByte = payload.first, payload.count > 1 else { return nil }
        let bytes = Data(payload.dropFirst())
        let decoded: String?
        switch encodingByte {
        case 0:
            decoded = String(data: bytes, encoding: .isoLatin1)
        case 1:
            decoded = String(data: bytes, encoding: .utf16)
        case 2:
            decoded = String(data: bytes, encoding: .utf16BigEndian)
        case 3:
            decoded = String(data: bytes, encoding: .utf8)
        default:
            decoded = String(data: bytes, encoding: .utf8) ?? String(data: bytes, encoding: .isoLatin1)
        }
        let cleaned = decoded?
            .replacingOccurrences(of: "\0", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return (cleaned?.isEmpty == false) ? cleaned : nil
    }

    private static func decodeID3APICFrame(_ payload: Data) -> Data? {
        let bytes = Array(payload)
        guard bytes.count > 4 else { return nil }
        let encoding = bytes[0]
        var idx = 1
        // Skip null-terminated MIME type
        while idx < bytes.count && bytes[idx] != 0 { idx += 1 }
        idx += 1 // skip null
        guard idx < bytes.count else { return nil }
        idx += 1 // skip picture type byte
        // Skip null-terminated description
        if encoding == 1 || encoding == 2 {
            while idx + 1 < bytes.count && !(bytes[idx] == 0 && bytes[idx + 1] == 0) {
                idx += 2
            }
            idx += 2
        } else {
            while idx < bytes.count && bytes[idx] != 0 { idx += 1 }
            idx += 1
        }
        guard idx < bytes.count else { return nil }
        let imageData = Data(bytes[idx...])
        return imageData.isEmpty ? nil : imageData
    }

    // MARK: - Cache Key

    private static func makeCacheKey(for url: URL, options: NativeDSDDecodeOptions) -> String {
        let vals = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        let size = vals?.fileSize ?? 0
        let mtime = Int64((vals?.contentModificationDate?.timeIntervalSince1970 ?? 0) * 1000)
        let gainTenths = Int((options.gainBoostDB * 10.0).rounded())
        let input = "\(url.standardizedFileURL.path)|\(size)|\(mtime)|\(options.targetSampleRate.rawValue)|\(gainTenths)|\(options.softLimiterEnabled ? 1 : 0)"
        let digest = SHA256.hash(data: Data(input.utf8))
        return digest.prefix(16).map { String(format: "%02x", $0) }.joined()
    }
}

// MARK: - Ogg-Vorbis Metadata & Exact Duration Parser

public struct OggVorbisMetadata: Equatable, Sendable {
    public let sampleRate: Int
    public let channels: Int
    public let nominalBitrateBps: Int?
    public let durationSeconds: Double?
    public let vendor: String?
    public let title: String?
    public let artist: String?
    public let album: String?
    public let year: String?
    public let trackNumber: Int?
    public let comments: [String: String]

    public init(
        sampleRate: Int,
        channels: Int,
        nominalBitrateBps: Int? = nil,
        durationSeconds: Double? = nil,
        vendor: String? = nil,
        title: String? = nil,
        artist: String? = nil,
        album: String? = nil,
        year: String? = nil,
        trackNumber: Int? = nil,
        comments: [String: String] = [:]
    ) {
        self.sampleRate = sampleRate
        self.channels = channels
        self.nominalBitrateBps = nominalBitrateBps
        self.durationSeconds = durationSeconds
        self.vendor = vendor
        self.title = title
        self.artist = artist
        self.album = album
        self.year = year
        self.trackNumber = trackNumber
        self.comments = comments
    }

    public func toExtendedMetadata() -> ExtendedAudioFormatMetadata {
        ExtendedAudioFormatMetadata(
            formatName: "Ogg Vorbis",
            sampleRate: sampleRate,
            channels: channels,
            bitDepth: nil,
            durationSeconds: durationSeconds,
            title: title,
            artist: artist,
            album: album,
            year: year,
            trackNumber: trackNumber,
            isNativeHardwareDecodable: false
        )
    }
}

public enum OggVorbisMetadataParser {
    private static let vorbisIDMagic = Data([0x01, 0x76, 0x6F, 0x72, 0x62, 0x69, 0x73]) // "\x01vorbis"
    private static let vorbisCommentMagic = Data([0x03, 0x76, 0x6F, 0x72, 0x62, 0x69, 0x73]) // "\x03vorbis"
    private static let oggMagic = Data("OggS".utf8)

    public static func isOggVorbisFile(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url),
              let head = try? handle.read(upToCount: 128) else {
            return false
        }
        try? handle.close()
        return head.count >= 35
            && head.prefix(4) == oggMagic
            && head.range(of: vorbisIDMagic) != nil
    }

    public static func inspect(fileURL: URL) -> OggVorbisMetadata? {
        guard let handle = try? FileHandle(forReadingFrom: fileURL) else { return nil }
        defer { try? handle.close() }

        let fileSize = (try? handle.seekToEnd()) ?? 0
        guard fileSize >= 58 else { return nil }

        // Read head region (up to 128 KB for identification + Vorbis comment header packets)
        try? handle.seek(toOffset: 0)
        let headBytesToRead = Int(min(fileSize, 131_072))
        guard let headData = try? handle.read(upToCount: headBytesToRead) else { return nil }

        // Read tail region (last 64 KB) to locate the final OggS page granule position accurately
        let tailLen = min(fileSize, 65_536)
        let tailData: Data
        if fileSize <= UInt64(headBytesToRead) {
            tailData = headData
        } else {
            try? handle.seek(toOffset: fileSize - tailLen)
            tailData = (try? handle.read(upToCount: Int(tailLen))) ?? Data()
        }

        return parse(headData: headData, tailData: tailData)
    }

    public static func inspect(data: Data) -> OggVorbisMetadata? {
        parse(headData: data, tailData: data)
    }

    private static func parse(headData: Data, tailData: Data) -> OggVorbisMetadata? {
        guard headData.count >= 58, headData.prefix(4) == oggMagic else { return nil }

        var offset = 0
        var targetSerial: UInt32?
        var pendingPacket = Data()
        var packets: [Data] = []
        var lastGranuleInHead: UInt64 = 0

        while offset + 27 <= headData.count && packets.count < 2 {
            guard headData[offset..<(offset + 4)] == oggMagic else {
                offset += 1
                continue
            }
            let headerType = headData[offset + 5]
            let granule = readUInt64LE(headData, at: offset + 6)
            let serial = readUInt32LE(headData, at: offset + 14)
            let segmentCount = Int(headData[offset + 26])
            let tableStart = offset + 27
            let payloadStart = tableStart + segmentCount
            guard payloadStart <= headData.count else { break }

            var pagePayloadLen = 0
            for i in 0..<segmentCount {
                pagePayloadLen += Int(headData[tableStart + i])
            }
            let pageEnd = payloadStart + pagePayloadLen
            guard pageEnd <= headData.count else { break }

            if targetSerial == nil {
                targetSerial = serial
            }
            if serial == targetSerial {
                if granule != UInt64.max && granule > lastGranuleInHead {
                    lastGranuleInHead = granule
                }
                if (headerType & 0x01) == 0 && !pendingPacket.isEmpty {
                    pendingPacket.removeAll(keepingCapacity: true)
                }
                var segCursor = payloadStart
                for i in 0..<segmentCount {
                    let segLen = Int(headData[tableStart + i])
                    pendingPacket.append(headData[segCursor..<(segCursor + segLen)])
                    segCursor += segLen
                    if segLen < 255 {
                        packets.append(pendingPacket)
                        pendingPacket = Data()
                        if packets.count >= 2 { break }
                    }
                }
            }

            offset = pageEnd
        }

        guard let idPacket = packets.first,
              idPacket.count >= 30,
              idPacket.prefix(7) == vorbisIDMagic else {
            return nil
        }

        let vorbisVersion = readUInt32LE(idPacket, at: 7)
        guard vorbisVersion == 0 else { return nil }
        let channels = Int(idPacket[11])
        let sampleRate = Int(readUInt32LE(idPacket, at: 12))
        guard channels > 0 && sampleRate > 0 else { return nil }

        let nominalBitrateRaw = Int32(bitPattern: readUInt32LE(idPacket, at: 20))
        let nominalBitrate = nominalBitrateRaw > 0 ? Int(nominalBitrateRaw) : nil

        var vendor: String?
        var comments: [String: String] = [:]
        if packets.count >= 2 {
            let parsedComments = parseVorbisComments(packets[1])
            vendor = parsedComments?.vendor
            comments = parsedComments?.comments ?? [:]
        }

        let lastGranule = max(
            lastGranuleInHead,
            findLastGranulePosition(in: tailData, matchingSerial: targetSerial) ?? 0
        )
        let duration: Double? = lastGranule > 0 ? Double(lastGranule) / Double(sampleRate) : nil

        func nonEmpty(_ key: String) -> String? {
            guard let v = comments[key]?.trimmingCharacters(in: .whitespacesAndNewlines), !v.isEmpty else {
                return nil
            }
            return v
        }

        let year = nonEmpty("DATE") ?? nonEmpty("YEAR")
        let trackNumber: Int? = nonEmpty("TRACKNUMBER").flatMap { raw in
            Int(raw.split(separator: "/").first.map(String.init) ?? raw)
        }

        return OggVorbisMetadata(
            sampleRate: sampleRate,
            channels: channels,
            nominalBitrateBps: nominalBitrate,
            durationSeconds: duration,
            vendor: vendor,
            title: nonEmpty("TITLE"),
            artist: nonEmpty("ARTIST") ?? nonEmpty("ALBUMARTIST"),
            album: nonEmpty("ALBUM"),
            year: year.map { String($0.prefix(4)) },
            trackNumber: trackNumber,
            comments: comments
        )
    }

    private static func parseVorbisComments(_ packet: Data) -> (vendor: String?, comments: [String: String])? {
        guard packet.count >= 15, packet.prefix(7) == vorbisCommentMagic else { return nil }
        var cursor = 7
        let vendorLen = Int(readUInt32LE(packet, at: cursor))
        cursor += 4
        guard vendorLen >= 0 && cursor + vendorLen + 4 <= packet.count else { return nil }
        let vendor = String(data: packet[cursor..<(cursor + vendorLen)], encoding: .utf8)
        cursor += vendorLen

        let count = Int(readUInt32LE(packet, at: cursor))
        cursor += 4
        var comments: [String: String] = [:]
        let safeCount = min(count, 512)
        for _ in 0..<safeCount {
            guard cursor + 4 <= packet.count else { break }
            let len = Int(readUInt32LE(packet, at: cursor))
            cursor += 4
            guard len >= 0 && cursor + len <= packet.count else { break }
            if let entry = String(data: packet[cursor..<(cursor + len)], encoding: .utf8),
               let eq = entry.firstIndex(of: "=") {
                let key = String(entry[..<eq]).uppercased()
                let value = String(entry[entry.index(after: eq)...])
                if !key.isEmpty && comments[key] == nil {
                    comments[key] = value
                }
            }
            cursor += len
        }
        return (vendor, comments)
    }

    private static func findLastGranulePosition(in data: Data, matchingSerial serial: UInt32?) -> UInt64? {
        guard data.count >= 27 else { return nil }
        var bestGranule: UInt64?
        var searchStart = data.startIndex
        while let matchRange = data.range(of: oggMagic, in: searchStart..<data.endIndex) {
            let absOffset = matchRange.lowerBound
            guard absOffset + 27 <= data.endIndex else { break }
            let relOffset = absOffset - data.startIndex
            let pageVersion = data[absOffset + 4]
            let pageSerial = readUInt32LE(data, at: relOffset + 14)
            let granule = readUInt64LE(data, at: relOffset + 6)
            if pageVersion == 0,
               (serial == nil || pageSerial == serial),
               granule != UInt64.max,
               granule > 0 {
                bestGranule = max(bestGranule ?? 0, granule)
            }
            searchStart = absOffset + 4
        }
        return bestGranule
    }
}

// MARK: - Format Capability Matrix

public enum AudioFormatDecodingTier: String, Codable, CaseIterable, Sendable {
    case hardwareNative
    case onDeviceSoftDecoded
    case metadataAndServerTranscode

    public var badgeTitle: String {
        switch self {
        case .hardwareNative: return "原生硬解"
        case .onDeviceSoftDecoded: return "端侧原生软解"
        case .metadataAndServerTranscode: return "元信息索引·服务端转码"
        }
    }
}

public struct AudioFormatSupportDescriptor: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let extensions: [String]
    public let tier: AudioFormatDecodingTier
    public let maxSpecSummary: String
    public let detailDescription: String

    public init(
        id: String,
        name: String,
        extensions: [String],
        tier: AudioFormatDecodingTier,
        maxSpecSummary: String,
        detailDescription: String
    ) {
        self.id = id
        self.name = name
        self.extensions = extensions
        self.tier = tier
        self.maxSpecSummary = maxSpecSummary
        self.detailDescription = detailDescription
    }

    public static let catalog: [AudioFormatSupportDescriptor] = [
        AudioFormatSupportDescriptor(
            id: "flac-alac",
            name: "FLAC / ALAC",
            extensions: ["flac", "alac", "m4a"],
            tier: .hardwareNative,
            maxSpecSummary: "最高 384 kHz / 24-32 bit 无损",
            detailDescription: "Apple CoreAudio 硬件直解，零转码无损直出并支持无缝切歌与 EQ。"
        ),
        AudioFormatSupportDescriptor(
            id: "wav-aiff",
            name: "WAV / AIFF",
            extensions: ["wav", "aiff", "aif"],
            tier: .hardwareNative,
            maxSpecSummary: "未压缩 Linear PCM",
            detailDescription: "系统底层直接读取 PCM 采样帧，低延迟、高保真播放。"
        ),
        AudioFormatSupportDescriptor(
            id: "aac-mp3",
            name: "AAC / MP3",
            extensions: ["aac", "m4a", "mp3"],
            tier: .hardwareNative,
            maxSpecSummary: "高效有损 / 低功耗",
            detailDescription: "硬件音频管线原生支持，兼顾兼容性与续航表现。"
        ),
        AudioFormatSupportDescriptor(
            id: "dsd-dsf-dff",
            name: "DSD (Sony DSF / Philips DSDIFF)",
            extensions: ["dsf", "dff"],
            tier: .onDeviceSoftDecoded,
            maxSpecSummary: "DSD64 / DSD128 / DSD256 (1-bit PDM)",
            detailDescription: "端侧 64 阶 Blackman-Harris 窗函数 sinc FIR 抽取滤波，纯本地实时转为 44.1/88.2/176.4 kHz 32-bit Float PCM 缓存播放。"
        ),
        AudioFormatSupportDescriptor(
            id: "ogg-opus",
            name: "Ogg Opus",
            extensions: ["opus", "ogg"],
            tier: .onDeviceSoftDecoded,
            maxSpecSummary: "48 kHz AudioToolbox 软解",
            detailDescription: "端侧解析 OggS 封装与 OpusHead/OpusTags，并通过系统 AudioToolbox 解码为本地 PCM 缓存。"
        ),
        AudioFormatSupportDescriptor(
            id: "ogg-vorbis",
            name: "Ogg Vorbis",
            extensions: ["ogg"],
            tier: .metadataAndServerTranscode,
            maxSpecSummary: "本地提取 Vorbis 标签与精确时长",
            detailDescription: "端侧完整解析标题/歌手/专辑与精确时长；播放建议通过 Navidrome / Jellyfin 服务端实时转码。"
        ),
        AudioFormatSupportDescriptor(
            id: "wavpack",
            name: "WavPack",
            extensions: ["wv"],
            tier: .metadataAndServerTranscode,
            maxSpecSummary: "本地提取 wvpk 头与 APEv2 标签",
            detailDescription: "支持本地入库与技术参数索引；播放建议通过 NAS 媒体服务端转码或转为 FLAC/ALAC。"
        ),
        AudioFormatSupportDescriptor(
            id: "monkeys-audio",
            name: "Monkey's Audio",
            extensions: ["ape"],
            tier: .metadataAndServerTranscode,
            maxSpecSummary: "本地提取 MAC 头与 APEv2 标签",
            detailDescription: "支持本地入库与 APEv2 标签/时长解析；播放建议通过 NAS 服务端转码或桌面端转 FLAC。"
        )
    ]
}

// MARK: - Lossless Decoder Configuration Store

@Observable
@MainActor
public final class LosslessDecoderConfigStore {
    public static let shared = LosslessDecoderConfigStore()

    private enum Keys {
        static let outputSampleRate = "com.hjz101.music.losslessDecoder.dsdOutputSampleRate"
        static let gainBoostDB = "com.hjz101.music.losslessDecoder.dsdGainBoostDB"
        static let softLimiterEnabled = "com.hjz101.music.losslessDecoder.dsdSoftLimiterEnabled"
    }

    private let defaults: UserDefaults

    public var dsdOutputSampleRate: DSDTargetSampleRate {
        didSet {
            defaults.set(dsdOutputSampleRate.rawValue, forKey: Keys.outputSampleRate)
        }
    }

    public var dsdGainBoostDB: Double {
        didSet {
            let clamped = min(6.0, max(0.0, dsdGainBoostDB))
            if clamped != dsdGainBoostDB {
                dsdGainBoostDB = clamped
                return
            }
            defaults.set(clamped, forKey: Keys.gainBoostDB)
        }
    }

    public var dsdSoftLimiterEnabled: Bool {
        didSet {
            defaults.set(dsdSoftLimiterEnabled, forKey: Keys.softLimiterEnabled)
        }
    }

    public var currentDecodeOptions: NativeDSDDecodeOptions {
        NativeDSDDecodeOptions(
            targetSampleRate: dsdOutputSampleRate,
            gainBoostDB: dsdGainBoostDB,
            softLimiterEnabled: dsdSoftLimiterEnabled
        )
    }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if defaults.object(forKey: Keys.outputSampleRate) != nil,
           let rate = DSDTargetSampleRate(rawValue: defaults.integer(forKey: Keys.outputSampleRate)) {
            self.dsdOutputSampleRate = rate
        } else {
            self.dsdOutputSampleRate = .hz88200
        }

        if defaults.object(forKey: Keys.gainBoostDB) != nil {
            self.dsdGainBoostDB = min(6.0, max(0.0, defaults.double(forKey: Keys.gainBoostDB)))
        } else {
            self.dsdGainBoostDB = 6.0
        }

        if defaults.object(forKey: Keys.softLimiterEnabled) != nil {
            self.dsdSoftLimiterEnabled = defaults.bool(forKey: Keys.softLimiterEnabled)
        } else {
            self.dsdSoftLimiterEnabled = true
        }
    }

    public func resetToDefaults() {
        dsdOutputSampleRate = .hz88200
        dsdGainBoostDB = 6.0
        dsdSoftLimiterEnabled = true
    }

    public func decodedDSDCacheBytes(in directory: URL? = nil) -> Int64 {
        let dir = directory ?? NativeDSDDecoder.defaultCacheDirectory()
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else {
            return 0
        }
        return urls.reduce(Int64(0)) { total, url in
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
            return total + Int64(size)
        }
    }

    public func decodedDSDCacheFileCount(in directory: URL? = nil) -> Int {
        let dir = directory ?? NativeDSDDecoder.defaultCacheDirectory()
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else {
            return 0
        }
        return urls.filter { $0.pathExtension.lowercased() == "caf" }.count
    }

    @discardableResult
    public func clearDecodedDSDCache(in directory: URL? = nil) -> Int64 {
        let dir = directory ?? NativeDSDDecoder.defaultCacheDirectory()
        let before = decodedDSDCacheBytes(in: dir)
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else {
            return 0
        }
        for url in urls {
            try? FileManager.default.removeItem(at: url)
        }
        return before
    }
}

// MARK: - Binary Read Helpers

private func readUInt16BE(_ data: Data, at offset: Int) -> UInt16 {
    let base = data.startIndex + offset
    return (UInt16(data[base]) << 8) | UInt16(data[base + 1])
}

private func readUInt32LE(_ data: Data, at offset: Int) -> UInt32 {
    let base = data.startIndex + offset
    return UInt32(data[base])
        | (UInt32(data[base + 1]) << 8)
        | (UInt32(data[base + 2]) << 16)
        | (UInt32(data[base + 3]) << 24)
}

private func readUInt32BE(_ data: Data, at offset: Int) -> UInt32 {
    let base = data.startIndex + offset
    return (UInt32(data[base]) << 24)
        | (UInt32(data[base + 1]) << 16)
        | (UInt32(data[base + 2]) << 8)
        | UInt32(data[base + 3])
}

private func readUInt64LE(_ data: Data, at offset: Int) -> UInt64 {
    let lo = UInt64(readUInt32LE(data, at: offset))
    let hi = UInt64(readUInt32LE(data, at: offset + 4))
    return lo | (hi << 32)
}

private func readUInt64BE(_ data: Data, at offset: Int) -> UInt64 {
    let hi = UInt64(readUInt32BE(data, at: offset))
    let lo = UInt64(readUInt32BE(data, at: offset + 4))
    return (hi << 32) | lo
}

private func readSyncSafeUInt32(_ data: Data, at offset: Int) -> UInt32 {
    let base = data.startIndex + offset
    return ((UInt32(data[base]) & 0x7F) << 21)
        | ((UInt32(data[base + 1]) & 0x7F) << 14)
        | ((UInt32(data[base + 2]) & 0x7F) << 7)
        | (UInt32(data[base + 3]) & 0x7F)
}
