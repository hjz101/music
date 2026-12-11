@preconcurrency import AVFoundation
import Foundation

public struct LocalTranscodeResult: Equatable, Sendable {
    public let outputURL: URL
    public let sourceBytes: Int64
    public let outputBytes: Int64

    public var savedBytes: Int64 {
        max(0, sourceBytes - outputBytes)
    }

    public init(outputURL: URL, sourceBytes: Int64, outputBytes: Int64) {
        self.outputURL = outputURL
        self.sourceBytes = sourceBytes
        self.outputBytes = outputBytes
    }
}

public enum LocalTranscodeError: Error, LocalizedError, Equatable, Sendable {
    case unsupportedInputFormat
    case noAudioTrack
    case exportFailed(String)
    case emptyOutput

    public var errorDescription: String? {
        switch self {
        case .unsupportedInputFormat:
            return "仅支持将无损音频（FLAC / WAV / AIFF / ALAC）转为 AAC"
        case .noAudioTrack:
            return "未在源文件中找到有效音频轨道"
        case .exportFailed(let msg):
            return "转码失败：\(msg)"
        case .emptyOutput:
            return "转码输出文件为空"
        }
    }
}

/// Converts local lossless audio files (`flac`, `wav`, `aiff`, `aif`, `alac`) into compact 256 kbps AAC `.m4a`
/// via `AVAssetReader` (Linear PCM decode) -> `AVAssetWriter` (`kAudioFormatMPEG4AAC`), preserving common metadata.
public enum LocalAudioTranscoder {
    public static let losslessExtensions: Set<String> = ["flac", "wav", "aiff", "aif", "alac"]

    public static func isLosslessExtension(_ ext: String) -> Bool {
        losslessExtensions.contains(ext.lowercased())
    }

    public static func estimatedAACBytes(fromLosslessBytes bytes: Int64) -> Int64 {
        guard bytes > 0 else { return 0 }
        return max(1024, Int64(Double(bytes) * 0.25))
    }

    public static func transcodeToM4A(
        sourceURL: URL,
        outputDirectory: URL,
        baseFileName: String? = nil,
        bitrateBps: Int = 256_000
    ) async throws -> LocalTranscodeResult {
        let ext = sourceURL.pathExtension.lowercased()
        guard isLosslessExtension(ext) else {
            throw LocalTranscodeError.unsupportedInputFormat
        }

        let sourceSize = Int64((try? sourceURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)

        let rawStem = (baseFileName ?? sourceURL.deletingPathExtension().lastPathComponent)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let safeStem = WiFiTransferPolicy.sanitizeFileName(rawStem.isEmpty ? "Audio" : rawStem) ?? "Audio"
        let cleanStem: String
        let stemExt = (safeStem as NSString).pathExtension.lowercased()
        if !stemExt.isEmpty && (losslessExtensions.contains(stemExt) || LocalLibraryManager.supportedExtensions.contains(stemExt)) {
            cleanStem = (safeStem as NSString).deletingPathExtension
        } else {
            cleanStem = safeStem
        }

        let batchDir = outputDirectory.appendingPathComponent(UUID().uuidString.prefix(8).lowercased(), isDirectory: true)
        try FileManager.default.createDirectory(at: batchDir, withIntermediateDirectories: true)
        let destURL = batchDir.appendingPathComponent("\(cleanStem.isEmpty ? "Audio" : cleanStem).m4a")

        let safeBitrate = max(96_000, min(320_000, bitrateBps))
        do {
            try await runReaderWriterPipeline(
                sourceURL: sourceURL,
                outputURL: destURL,
                bitrateBps: safeBitrate
            )
        } catch {
            try? FileManager.default.removeItem(at: destURL)
            try? FileManager.default.removeItem(at: batchDir)
            if let transcodeErr = error as? LocalTranscodeError {
                throw transcodeErr
            }
            throw LocalTranscodeError.exportFailed(LogRedactor.redact(error.localizedDescription))
        }

        let outSize = Int64((try? destURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        guard outSize > 0 else {
            try? FileManager.default.removeItem(at: destURL)
            try? FileManager.default.removeItem(at: batchDir)
            throw LocalTranscodeError.emptyOutput
        }

        return LocalTranscodeResult(outputURL: destURL, sourceBytes: sourceSize, outputBytes: outSize)
    }

    private static func runReaderWriterPipeline(
        sourceURL: URL,
        outputURL: URL,
        bitrateBps: Int
    ) async throws {
        let worker = Task.detached(priority: .utility) {
            let asset = AVURLAsset(url: sourceURL)
            let audioTracks = (try? await asset.loadTracks(withMediaType: .audio)) ?? []
            guard let audioTrack = audioTracks.first else {
                throw LocalTranscodeError.noAudioTrack
            }

            let sanitizedMetadata = await buildSanitizedM4AMetadata(from: asset)
            var sampleRate: Double = 44100
            var channels: Int = 2
            if let descs = try? await audioTrack.load(.formatDescriptions),
               let first = descs.first,
               let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(first)?.pointee {
                if asbd.mSampleRate >= 32000 {
                    sampleRate = min(48000, asbd.mSampleRate)
                } else if asbd.mSampleRate > 0 {
                    sampleRate = 44100
                }
                if asbd.mChannelsPerFrame >= 1 {
                    channels = min(2, Int(asbd.mChannelsPerFrame))
                }
            }

            var layout = AudioChannelLayout()
            layout.mChannelLayoutTag = channels == 1 ? kAudioChannelLayoutTag_Mono : kAudioChannelLayoutTag_Stereo
            let layoutData = Data(bytes: &layout, count: MemoryLayout<AudioChannelLayout>.size)

            let reader = try AVAssetReader(asset: asset)
            let pcmSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: sampleRate,
                AVNumberOfChannelsKey: channels,
                AVChannelLayoutKey: layoutData,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false
            ]
            let readerOutput = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: pcmSettings)
            readerOutput.alwaysCopiesSampleData = false
            guard reader.canAdd(readerOutput) else {
                throw LocalTranscodeError.exportFailed("无法初始化无损解码管线")
            }
            reader.add(readerOutput)

            let writer = try AVAssetWriter(outputURL: outputURL, fileType: .m4a)
            if !sanitizedMetadata.isEmpty {
                writer.metadata = sanitizedMetadata
            }
            let aacSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: sampleRate,
                AVNumberOfChannelsKey: channels,
                AVChannelLayoutKey: layoutData,
                AVEncoderBitRateKey: bitrateBps
            ]
            let writerInput = AVAssetWriterInput(mediaType: .audio, outputSettings: aacSettings)
            writerInput.expectsMediaDataInRealTime = false
            guard writer.canAdd(writerInput) else {
                throw LocalTranscodeError.exportFailed("无法初始化 AAC 编码管线")
            }
            writer.add(writerInput)

            guard reader.startReading() else {
                throw LocalTranscodeError.exportFailed(reader.error?.localizedDescription ?? "读取源音频失败")
            }
            guard writer.startWriting() else {
                reader.cancelReading()
                throw LocalTranscodeError.exportFailed(writer.error?.localizedDescription ?? "创建目标音频失败")
            }
            writer.startSession(atSourceTime: .zero)

            while true {
                if Task.isCancelled {
                    reader.cancelReading()
                    writer.cancelWriting()
                    throw CancellationError()
                }
                if !writerInput.isReadyForMoreMediaData {
                    try await Task.sleep(nanoseconds: 5_000_000)
                    continue
                }
                if let sampleBuffer = readerOutput.copyNextSampleBuffer() {
                    if !writerInput.append(sampleBuffer) {
                        reader.cancelReading()
                        writer.cancelWriting()
                        throw LocalTranscodeError.exportFailed(writer.error?.localizedDescription ?? "写入 AAC 帧失败")
                    }
                } else {
                    break
                }
            }

            writerInput.markAsFinished()
            if reader.status == .failed {
                writer.cancelWriting()
                throw LocalTranscodeError.exportFailed(reader.error?.localizedDescription ?? "解码中断")
            }

            await writer.finishWriting()

            if writer.status != .completed {
                throw LocalTranscodeError.exportFailed(writer.error?.localizedDescription ?? "AAC 封装失败")
            }
        }
        try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: {
            worker.cancel()
        }
    }

    /// Rebuilds safe `.common` `AVMutableMetadataItem`s compatible with `.m4a` containers.
    private static func buildSanitizedM4AMetadata(from asset: AVURLAsset) async -> [AVMetadataItem] {
        let common = (try? await asset.load(.commonMetadata)) ?? []
        var clean: [AVMetadataItem] = []

        func appendString(key: AVMetadataKey, value: String?) {
            guard let v = value?.trimmingCharacters(in: .whitespacesAndNewlines), !v.isEmpty else { return }
            let item = AVMutableMetadataItem()
            item.keySpace = .common
            item.key = key as (NSCopying & NSObjectProtocol)
            item.value = v as (NSCopying & NSObjectProtocol)
            clean.append(item)
        }

        for item in common {
            guard let key = item.commonKey else { continue }
            switch key {
            case .commonKeyTitle, .commonKeyArtist, .commonKeyAlbumName:
                let str = try? await item.load(.stringValue)
                appendString(key: key, value: str)
            case .commonKeyArtwork:
                if let data = try? await item.load(.dataValue), !data.isEmpty, data.count <= 4 * 1024 * 1024 {
                    let art = AVMutableMetadataItem()
                    art.keySpace = .common
                    art.key = AVMetadataKey.commonKeyArtwork as (NSCopying & NSObjectProtocol)
                    art.value = data as (NSCopying & NSObjectProtocol)
                    clean.append(art)
                }
            default:
                break
            }
        }
        return clean
    }
}
