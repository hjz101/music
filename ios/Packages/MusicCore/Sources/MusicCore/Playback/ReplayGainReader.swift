@preconcurrency import AVFoundation
import Foundation

/// Normalization strategy for ReplayGain / LUFS loudness leveling.
public enum ReplayGainMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case off
    case track
    case album
    case auto

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .off: return "关闭"
        case .track: return "单曲均衡"
        case .album: return "专辑均衡"
        case .auto: return "智能均衡"
        }
    }
}

public struct ReplayGainInfo: Codable, Equatable, Sendable {
    /// Standard ReplayGain 1.0/2.0 reference loudness (-18 LUFS).
    public static let standardReferenceLUFS: Double = -18.0

    public let trackGainDB: Double
    public let trackPeak: Double?
    public let albumGainDB: Double?
    public let albumPeak: Double?
    public let integratedLUFS: Double?

    public init(
        trackGainDB: Double,
        trackPeak: Double? = nil,
        albumGainDB: Double? = nil,
        albumPeak: Double? = nil,
        integratedLUFS: Double? = nil
    ) {
        self.trackGainDB = max(-12.0, min(12.0, trackGainDB.isFinite ? trackGainDB : 0))
        if let peak = trackPeak, peak.isFinite, peak > 0 {
            self.trackPeak = peak
        } else {
            self.trackPeak = nil
        }
        if let albumGain = albumGainDB, albumGain.isFinite {
            self.albumGainDB = max(-12.0, min(12.0, albumGain))
        } else {
            self.albumGainDB = nil
        }
        if let aPeak = albumPeak, aPeak.isFinite, aPeak > 0 {
            self.albumPeak = aPeak
        } else {
            self.albumPeak = nil
        }
        if let lufs = integratedLUFS, lufs.isFinite {
            self.integratedLUFS = lufs
        } else {
            self.integratedLUFS = nil
        }
    }

    /// Computes peak-safe track gain in dB preventing clipping above `0 dBFS` when peak metadata is available.
    public var effectiveSafeGainDB: Double {
        Self.applyPeakGuard(gainDB: trackGainDB, peak: trackPeak)
    }

    /// Computes peak-safe gain in dB for the requested ReplayGain mode and target LUFS.
    /// - Parameters:
    ///   - mode: Off, track, album, or auto (prefers album gain when available and `preferAlbumInAuto` is true).
    ///   - targetLUFS: Desired integrated playback loudness (e.g. `-14.0` LUFS for streaming standard, `-18.0` LUFS for ReplayGain 2.0).
    ///   - preampDB: Additional ReplayGain preamp trim in dB.
    ///   - preferAlbumInAuto: Whether `.auto` mode should prefer album gain (e.g., when playing an album sequentially).
    ///   - preventClipping: Caps positive gain to keep peak below `0 dBFS`.
    public func effectiveSafeGainDB(
        mode: ReplayGainMode,
        targetLUFS: Double = LoudnessSettings.defaultTargetLUFS,
        preampDB: Double = 0.0,
        preferAlbumInAuto: Bool = true,
        preventClipping: Bool = true
    ) -> Double {
        guard mode != .off else { return 0 }
        let safeTarget = LoudnessSettings.normalizedTargetLUFS(targetLUFS)
        let safePreamp = preampDB.isFinite ? max(-6.0, min(6.0, preampDB)) : 0.0

        let useAlbum: Bool
        switch mode {
        case .off:
            return 0
        case .track:
            useAlbum = false
        case .album:
            useAlbum = (albumGainDB != nil)
        case .auto:
            useAlbum = preferAlbumInAuto && (albumGainDB != nil)
        }

        let baseGain: Double
        let peak: Double?
        if useAlbum, let aGain = albumGainDB {
            baseGain = aGain + (safeTarget - Self.standardReferenceLUFS)
            peak = albumPeak ?? trackPeak
        } else if let lufs = integratedLUFS {
            baseGain = safeTarget - lufs
            peak = trackPeak
        } else {
            baseGain = trackGainDB + (safeTarget - Self.standardReferenceLUFS)
            peak = trackPeak
        }

        let total = baseGain + safePreamp
        if preventClipping {
            return Self.applyPeakGuard(gainDB: total, peak: peak)
        }
        return max(-12.0, min(12.0, total.isFinite ? total : 0))
    }

    private static func applyPeakGuard(gainDB: Double, peak: Double?) -> Double {
        var gain = gainDB.isFinite ? gainDB : 0
        if let peak, peak > 0 {
            let maxGainBeforeClipDB = -20.0 * log10(peak)
            if maxGainBeforeClipDB.isFinite {
                gain = min(gain, maxGainBeforeClipDB)
            }
        }
        return max(-12.0, min(12.0, gain))
    }
}

/// Parses ReplayGain (`REPLAYGAIN_TRACK_GAIN`, `REPLAYGAIN_ALBUM_GAIN`, peaks), R128 (`R128_TRACK_GAIN`,
/// `R128_ALBUM_GAIN`), and Apple Sound Check (`iTunNORM`) metadata tags from audio files or raw tag dictionaries.
public enum ReplayGainReader {
    public static func parse(tags: [String: String]) -> ReplayGainInfo? {
        var normalized: [String: String] = [:]
        for (k, v) in tags {
            normalized[k.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()] = v.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        var trackGainDB: Double?
        if let rawGain = normalized["REPLAYGAIN_TRACK_GAIN"] ?? normalized["TXXX:REPLAYGAIN_TRACK_GAIN"] {
            trackGainDB = parseDecibelString(rawGain)
        } else if let r128 = normalized["R128_TRACK_GAIN"], let q78 = Double(r128) {
            // Opus R128_TRACK_GAIN is Q7.8 fixed-point dB relative to -23 LUFS (+5 dB aligns to -18 LUFS ReplayGain target).
            trackGainDB = (q78 / 256.0) + 5.0
        } else if let iTunNORM = normalized["ITUNNORM"] {
            trackGainDB = parseITunNORM(iTunNORM)
        }

        var albumGainDB: Double?
        if let rawAlbumGain = normalized["REPLAYGAIN_ALBUM_GAIN"] ?? normalized["TXXX:REPLAYGAIN_ALBUM_GAIN"] {
            albumGainDB = parseDecibelString(rawAlbumGain)
        } else if let r128Album = normalized["R128_ALBUM_GAIN"], let q78 = Double(r128Album) {
            albumGainDB = (q78 / 256.0) + 5.0
        }

        guard let resolvedTrackGain = trackGainDB ?? albumGainDB, resolvedTrackGain.isFinite else { return nil }

        let trackPeak: Double?
        if let rawPeak = normalized["REPLAYGAIN_TRACK_PEAK"] ?? normalized["TXXX:REPLAYGAIN_TRACK_PEAK"],
           let p = Double(rawPeak), p > 0 {
            trackPeak = p
        } else {
            trackPeak = nil
        }

        let albumPeak: Double?
        if let rawAlbumPeak = normalized["REPLAYGAIN_ALBUM_PEAK"] ?? normalized["TXXX:REPLAYGAIN_ALBUM_PEAK"],
           let p = Double(rawAlbumPeak), p > 0 {
            albumPeak = p
        } else {
            albumPeak = nil
        }

        return ReplayGainInfo(
            trackGainDB: resolvedTrackGain,
            trackPeak: trackPeak,
            albumGainDB: albumGainDB,
            albumPeak: albumPeak
        )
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
                    } else if combinedKey.contains("REPLAYGAIN_ALBUM_GAIN") {
                        tagMap["REPLAYGAIN_ALBUM_GAIN"] = val
                    } else if combinedKey.contains("REPLAYGAIN_ALBUM_PEAK") {
                        tagMap["REPLAYGAIN_ALBUM_PEAK"] = val
                    } else if combinedKey.contains("R128_TRACK_GAIN") {
                        tagMap["R128_TRACK_GAIN"] = val
                    } else if combinedKey.contains("R128_ALBUM_GAIN") {
                        tagMap["R128_ALBUM_GAIN"] = val
                    } else if combinedKey.contains("ITUNNORM") {
                        tagMap["ITUNNORM"] = val
                    }
                }
            }
        }
        return parse(tags: tagMap)
    }

    /// Resolves ReplayGain metadata from embedded tags first, falling back to ITU-R BS.1770 LUFS scanning + cache
    /// (including persisted batch-scanned album gain when available).
    public static func resolveGainInfo(
        for fileURL: URL,
        cacheKey: String? = nil,
        albumKey: String? = nil,
        targetLUFS: Double = LoudnessSettings.defaultTargetLUFS,
        analyzer: LoudnessAnalyzer = .shared
    ) async -> ReplayGainInfo? {
        let resolvedKey = (cacheKey?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
            ?? fileURL.path
        let cachedAlbum: LoudnessMeasurement? = {
            if let albumKey, let hit = analyzer.cache.albumMeasurement(forAlbumKey: albumKey) {
                return hit
            }
            return analyzer.cache.albumMeasurement(forTrackKey: resolvedKey)
        }()

        if let tagged = await read(from: fileURL) {
            if tagged.albumGainDB == nil, let cachedAlbum {
                let albumGainAtRef = ReplayGainInfo.standardReferenceLUFS - cachedAlbum.integratedLUFS
                return ReplayGainInfo(
                    trackGainDB: tagged.trackGainDB,
                    trackPeak: tagged.trackPeak,
                    albumGainDB: albumGainAtRef,
                    albumPeak: cachedAlbum.truePeakLinear > 0 ? cachedAlbum.truePeakLinear : tagged.albumPeak,
                    integratedLUFS: tagged.integratedLUFS
                )
            }
            return tagged
        }
        if let measurement = try? await analyzer.analyzeAndCache(fileURL: fileURL, cacheKey: resolvedKey) {
            return measurement.toReplayGainInfo(targetLUFS: targetLUFS, albumMeasurement: cachedAlbum)
        }
        return nil
    }
}
