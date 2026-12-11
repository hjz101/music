@preconcurrency import AVFoundation
import Foundation

public struct ReplayGainInfo: Equatable, Sendable {
    public let trackGainDB: Double
    public let trackPeak: Double?

    public init(trackGainDB: Double, trackPeak: Double? = nil) {
        self.trackGainDB = max(-12.0, min(12.0, trackGainDB.isFinite ? trackGainDB : 0))
        if let peak = trackPeak, peak.isFinite, peak > 0 {
            self.trackPeak = peak
        } else {
            self.trackPeak = nil
        }
    }

    /// Computes peak-safe gain in dB preventing clipping above `0 dBFS` when peak metadata is available.
    public var effectiveSafeGainDB: Double {
        var gain = trackGainDB
        if let peak = trackPeak, peak > 0 {
            let maxGainBeforeClipDB = -20.0 * log10(peak)
            if maxGainBeforeClipDB.isFinite {
                gain = min(gain, maxGainBeforeClipDB)
            }
        }
        return max(-12.0, min(12.0, gain))
    }
}

/// Parses ReplayGain (`REPLAYGAIN_TRACK_GAIN`, `REPLAYGAIN_TRACK_PEAK`), R128 (`R128_TRACK_GAIN`),
/// and Apple Sound Check (`iTunNORM`) metadata tags from audio files or raw tag dictionaries.
public enum ReplayGainReader {
    public static func parse(tags: [String: String]) -> ReplayGainInfo? {
        var normalized: [String: String] = [:]
        for (k, v) in tags {
            normalized[k.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()] = v.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        var gainDB: Double?
        if let rawGain = normalized["REPLAYGAIN_TRACK_GAIN"] ?? normalized["TXXX:REPLAYGAIN_TRACK_GAIN"] {
            gainDB = parseDecibelString(rawGain)
        } else if let r128 = normalized["R128_TRACK_GAIN"], let q78 = Double(r128) {
            // Opus R128_TRACK_GAIN is Q7.8 fixed-point dB relative to -23 LUFS (+5 dB aligns to -18 LUFS ReplayGain target).
            gainDB = (q78 / 256.0) + 5.0
        } else if let iTunNORM = normalized["ITUNNORM"] {
            gainDB = parseITunNORM(iTunNORM)
        }

        guard let gainDB, gainDB.isFinite else { return nil }
        let peak: Double?
        if let rawPeak = normalized["REPLAYGAIN_TRACK_PEAK"] ?? normalized["TXXX:REPLAYGAIN_TRACK_PEAK"],
           let p = Double(rawPeak), p > 0 {
            peak = p
        } else {
            peak = nil
        }
        return ReplayGainInfo(trackGainDB: gainDB, trackPeak: peak)
    }

    public static func parseDecibelString(_ raw: String) -> Double? {
        let cleaned = raw
            .replacingOccurrences(of: "db", with: "", options: .caseInsensitive)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let val = Double(cleaned), val.isFinite else { return nil }
        return val
    }

    /// Decodes Apple iTunes `iTunNORM` hex Sound Check string (first 2 fields are L/R milliwatt loudness relative to 1000).
    public static func parseITunNORM(_ raw: String) -> Double? {
        let hexTokens = raw
            .split(whereSeparator: { $0.isWhitespace })
            .prefix(2)
            .compactMap { UInt32($0, radix: 16) }
            .filter { $0 > 0 }
        guard let maxVal = hexTokens.max(), maxVal > 0 else { return nil }
        let db = 10.0 * log10(1000.0 / Double(maxVal))
        return db.isFinite ? max(-12.0, min(12.0, db)) : nil
    }

    /// Reads ReplayGain / Sound Check metadata asynchronously from a local audio file URL.
    public static func read(from fileURL: URL) async -> ReplayGainInfo? {
        let asset = AVURLAsset(url: fileURL)
        var tagMap: [String: String] = [:]

        let formats = (try? await asset.load(.availableMetadataFormats)) ?? []
        for format in formats {
            guard let items = try? await asset.loadMetadata(for: format) else { continue }
            for item in items {
                // Collect ALL key identifiers (ID3 TXXX & MP4 ---- store tag name in extraAttributes[.info] / identifier, while key is just "TXXX"/"----").
                var keyCandidates: [String] = []
                if let key = item.key as? String, !key.isEmpty {
                    keyCandidates.append(key)
                }
                if let extra = (try? await item.load(.extraAttributes))?[.info] as? String, !extra.isEmpty {
                    keyCandidates.append(extra)
                }
                if let rawId = item.identifier?.rawValue, !rawId.isEmpty {
                    keyCandidates.append(rawId)
                }
                guard !keyCandidates.isEmpty else { continue }
                let combinedKey = keyCandidates.joined(separator: "|").uppercased()
                if let val = try? await item.load(.stringValue), !val.isEmpty {
                    if combinedKey.contains("REPLAYGAIN_TRACK_GAIN") {
                        tagMap["REPLAYGAIN_TRACK_GAIN"] = val
                    } else if combinedKey.contains("REPLAYGAIN_TRACK_PEAK") {
                        tagMap["REPLAYGAIN_TRACK_PEAK"] = val
                    } else if combinedKey.contains("R128_TRACK_GAIN") {
                        tagMap["R128_TRACK_GAIN"] = val
                    } else if combinedKey.contains("ITUNNORM") {
                        tagMap["ITUNNORM"] = val
                    }
                }
            }
        }
        return parse(tags: tagMap)
    }
}
