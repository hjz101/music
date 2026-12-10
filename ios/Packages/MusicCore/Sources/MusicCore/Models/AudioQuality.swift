import Foundation

public enum AudioQuality: String, Codable, CaseIterable, Comparable, Sendable {
    case q128k = "128k"
    case q320k = "320k"
    case flac = "flac"
    case flac24bit = "flac24bit"
    case hires = "hires"
    case atmos = "atmos"
    case atmosPlus = "atmos_plus"
    case master = "master"

    private var rank: Int {
        switch self {
        case .q128k: return 0
        case .q320k: return 1
        case .flac: return 2
        case .flac24bit: return 3
        case .hires: return 4
        case .atmos: return 5
        case .atmosPlus: return 6
        case .master: return 7
        }
    }

    public static func < (lhs: AudioQuality, rhs: AudioQuality) -> Bool {
        lhs.rank < rhs.rank
    }

    public var displayName: String {
        switch self {
        case .q128k: return "标准 128k"
        case .q320k: return "高品 320k"
        case .flac: return "无损 FLAC"
        case .flac24bit: return "24bit 无损"
        case .hires: return "Hi-Res"
        case .atmos: return "全景声"
        case .atmosPlus: return "臻品全景声"
        case .master: return "臻品母带"
        }
    }

    public var musicFreeKey: String {
        switch self {
        case .q128k: return "low"
        case .q320k: return "standard"
        case .flac: return "high"
        case .flac24bit, .hires, .atmos, .atmosPlus, .master: return "super"
        }
    }

    public static func fromMusicFree(_ key: String) -> AudioQuality {
        switch key.lowercased() {
        case "low": return .q128k
        case "standard": return .q320k
        case "high": return .flac
        case "super": return .flac24bit
        default: return AudioQuality(rawValue: key.lowercased()) ?? .q320k
        }
    }

    public static func fromQTAlias(_ key: String) -> AudioQuality {
        switch key.lowercased() {
        case "standard", "128k": return .q128k
        case "exhigh", "320k": return .q320k
        case "lossless", "flac": return .flac
        case "lossless+", "flac24bit": return .flac24bit
        case "hires": return .hires
        case "atmos": return .atmos
        case "atmos_plus": return .atmosPlus
        case "master": return .master
        default: return AudioQuality(rawValue: key.lowercased()) ?? .q320k
        }
    }

    public func fallbackChain() -> [AudioQuality] {
        Self.allCases.filter { $0 <= self }.sorted(by: >)
    }
}
