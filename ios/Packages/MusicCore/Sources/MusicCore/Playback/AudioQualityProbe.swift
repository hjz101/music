import Foundation

public struct AudioQualityProbeResult: Equatable, Sendable {
    public let detectedQuality: AudioQuality
    public let sampleRateHz: Int?
    public let bitDepth: Int?

    public init(detectedQuality: AudioQuality, sampleRateHz: Int? = nil, bitDepth: Int? = nil) {
        self.detectedQuality = detectedQuality
        self.sampleRateHz = sampleRateHz
        self.bitDepth = bitDepth
    }

    public var formattedDetail: String? {
        guard let sampleRateHz, let bitDepth, sampleRateHz > 0, bitDepth > 0 else { return nil }
        let khz: String
        if sampleRateHz % 1000 == 0 {
            khz = "\(sampleRateHz / 1000)kHz"
        } else {
            khz = String(format: "%.1fkHz", Double(sampleRateHz) / 1000.0)
        }
        return "\(khz)/\(bitDepth)bit"
    }
}

/// Lightweight 42-byte Range probe that inspects actual audio stream headers
/// (FLAC STREAMINFO sample rate & bit depth, RIFF WAVE, or MP3/AAC magic bytes)
/// so the player can display verified audio quality instead of blindly trusting plugin labels.
public enum AudioQualityProbe {
    public static func inspectHeader(
        _ data: Data,
        contentType: String? = nil,
        claimedQuality: AudioQuality? = nil
    ) -> AudioQualityProbeResult? {
        let bytes = [UInt8](data)

        // FLAC STREAMINFO metadata block (4-byte "fLaC" + 4-byte block header + 34-byte STREAMINFO)
        if bytes.count >= 42,
           bytes[0] == 0x66, bytes[1] == 0x4C, bytes[2] == 0x61, bytes[3] == 0x43,
           (bytes[4] & 0x7F) == 0,
           bytes[5] == 0, bytes[6] == 0, bytes[7] == 34 {
            var info: UInt64 = 0
            for i in 18..<26 {
                info = (info << 8) | UInt64(bytes[i])
            }
            let sampleRate = Int(info >> 44)
            let bitDepth = Int(((info >> 36) & 0x1F) + 1)
            if sampleRate > 0 {
                let quality: AudioQuality
                if sampleRate > 48_000 {
                    quality = .hires
                } else if bitDepth > 16 {
                    quality = .flac24bit
                } else {
                    quality = .flac
                }
                return AudioQualityProbeResult(
                    detectedQuality: quality,
                    sampleRateHz: sampleRate,
                    bitDepth: bitDepth
                )
            }
        }

        // RIFF WAVE / PCM
        if bytes.count >= 12,
           bytes[0] == 0x52, bytes[1] == 0x49, bytes[2] == 0x46, bytes[3] == 0x46,
           bytes[8] == 0x57, bytes[9] == 0x41, bytes[10] == 0x56, bytes[11] == 0x45 {
            return AudioQualityProbeResult(detectedQuality: .flac)
        }

        let mime = contentType?.lowercased() ?? ""
        let isId3Mp3 = bytes.count >= 3 && bytes[0] == 0x49 && bytes[1] == 0x44 && bytes[2] == 0x33
        let isRawMp3 = bytes.count >= 2 && bytes[0] == 0xFF && (bytes[1] & 0xE0) == 0xE0 && (bytes[1] & 0x06) != 0x00
        let isAdtsAac = bytes.count >= 2 && bytes[0] == 0xFF && (bytes[1] & 0xF6) == 0xF0

        if isId3Mp3 || isRawMp3 || isAdtsAac || mime.contains("mpeg") || mime.contains("aac") {
            let honestLossy: AudioQuality = (claimedQuality == .q128k) ? .q128k : .q320k
            return AudioQualityProbeResult(detectedQuality: honestLossy)
        }

        return nil
    }

    public static func probeRemoteURL(
        _ url: URL,
        headers: [String: String] = [:],
        claimedQuality: AudioQuality? = nil
    ) async -> AudioQualityProbeResult? {
        guard !AppExperienceModesStore.isOffline else { return nil }
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            return nil
        }
        var request = URLRequest(url: url, timeoutInterval: 4.0)
        request.httpMethod = "GET"
        request.setValue("bytes=0-41", forHTTPHeaderField: "Range")
        for (k, v) in headers where k.lowercased() != "range" {
            request.setValue(v, forHTTPHeaderField: k)
        }
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode), data.count >= 4 else {
                return nil
            }
            let contentType = http.value(forHTTPHeaderField: "Content-Type")
            return inspectHeader(data.prefix(42), contentType: contentType, claimedQuality: claimedQuality)
        } catch {
            return nil
        }
    }
}
