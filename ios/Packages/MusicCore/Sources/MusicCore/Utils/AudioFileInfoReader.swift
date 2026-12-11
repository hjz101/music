@preconcurrency import AVFoundation
import CoreAudio
import CoreMedia
import Foundation

public struct AudioTechnicalInfo: Equatable, Sendable {
    public let codec: String?
    public let sampleRateHz: Double?
    public let bitrateKbps: Double?
    public let channelCount: Int?
    public let fileSizeBytes: Int64?
    public let fileExtension: String?

    public init(
        codec: String? = nil,
        sampleRateHz: Double? = nil,
        bitrateKbps: Double? = nil,
        channelCount: Int? = nil,
        fileSizeBytes: Int64? = nil,
        fileExtension: String? = nil
    ) {
        self.codec = codec
        self.sampleRateHz = sampleRateHz
        self.bitrateKbps = bitrateKbps
        self.channelCount = channelCount
        self.fileSizeBytes = fileSizeBytes
        self.fileExtension = fileExtension
    }
}

public enum AudioFileInfoReader {
    public static func inspect(url: URL) async -> AudioTechnicalInfo {
        let ext = url.pathExtension.isEmpty ? nil : url.pathExtension.uppercased()
        let fileSize: Int64? = {
            guard url.isFileURL,
                  let vals = try? url.resourceValues(forKeys: [.fileSizeKey]),
                  let size = vals.fileSize else {
                return nil
            }
            return Int64(size)
        }()

        let asset = AVURLAsset(url: url)
        var codec: String?
        var sampleRate: Double?
        var channels: Int?
        var bitrateKbps: Double?

        if let tracks = try? await asset.loadTracks(withMediaType: .audio),
           let audioTrack = tracks.first {
            if let rate = try? await audioTrack.load(.estimatedDataRate), rate.isFinite, rate > 0 {
                bitrateKbps = Double(rate) / 1000.0
            }
            if let descriptions = try? await audioTrack.load(.formatDescriptions),
               let firstDesc = descriptions.first {
                if let asbdPtr = CMAudioFormatDescriptionGetStreamBasicDescription(firstDesc) {
                    let asbd = asbdPtr.pointee
                    if asbd.mSampleRate > 0 {
                        sampleRate = asbd.mSampleRate
                    }
                    if asbd.mChannelsPerFrame > 0 {
                        channels = Int(asbd.mChannelsPerFrame)
                    }
                    codec = Self.codecName(for: asbd.mFormatID)
                }
            }
        }

        // Fallback bitrate estimate from file size / duration when estimatedDataRate is unavailable (e.g. FLAC/WAV)
        if bitrateKbps == nil, let fileSize, fileSize > 0,
           let cmDur = try? await asset.load(.duration), cmDur.isNumeric, cmDur.seconds > 0 {
            bitrateKbps = (Double(fileSize) * 8.0) / (cmDur.seconds * 1000.0)
        }

        return AudioTechnicalInfo(
            codec: codec ?? ext,
            sampleRateHz: sampleRate,
            bitrateKbps: bitrateKbps,
            channelCount: channels,
            fileSizeBytes: fileSize,
            fileExtension: ext
        )
    }

    public static func codecName(for formatID: AudioFormatID) -> String? {
        switch formatID {
        case kAudioFormatFLAC: return "FLAC"
        case kAudioFormatAppleLossless: return "ALAC"
        case kAudioFormatMPEG4AAC, kAudioFormatMPEG4AAC_HE, kAudioFormatMPEG4AAC_HE_V2: return "AAC"
        case kAudioFormatMPEGLayer3: return "MP3"
        case kAudioFormatLinearPCM: return "PCM"
        case kAudioFormatOpus: return "Opus"
        default: return nil
        }
    }
}
