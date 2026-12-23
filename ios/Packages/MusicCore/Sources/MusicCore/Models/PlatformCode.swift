import Foundation

public enum PlatformCode: Codable, Hashable, Sendable, Identifiable {
    case tx
    case wy
    case kg
    case kw
    case mg
    case qs
    case custom(String)

    public var id: String { code }

    public var code: String {
        switch self {
        case .tx: return "tx"
        case .wy: return "wy"
        case .kg: return "kg"
        case .kw: return "kw"
        case .mg: return "mg"
        case .qs: return "qs"
        case .custom(let raw): return raw
        }
    }

    public var displayName: String {
        switch self {
        case .tx: return "QQ音乐"
        case .wy: return "网易云音乐"
        case .kg: return "酷狗音乐"
        case .kw: return "酷我音乐"
        case .mg: return "咪咕音乐"
        case .qs: return "汽水音乐"
        case .custom(let raw): return raw
        }
    }

    public static func normalize(_ raw: String) -> PlatformCode {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let lowered = trimmed.lowercased()
        switch lowered {
        case "tx", "qq", "qqmusic", "qq音乐", "tencent", "企鹅", "企鹅音乐":
            return .tx
        case "wy", "netease", "cloudmusic", "163", "网易", "网易云", "网易云音乐", "小蜗":
            return .wy
        case "kg", "kugou", "酷狗", "酷狗音乐":
            return .kg
        case "kw", "kuwo", "酷我", "酷我音乐":
            return .kw
        case "mg", "migu", "咪咕", "咪咕音乐":
            return .mg
        case "qs", "sd", "qishui", "soda", "汽水", "汽水音乐":
            return .qs
        default:
            if lowered.contains("qq") || lowered.contains("tencent") || lowered.contains("企鹅") {
                return .tx
            }
            if lowered.contains("网易") || lowered.contains("netease") || lowered.contains("163") {
                return .wy
            }
            if lowered.contains("酷狗") || lowered.contains("kugou") {
                return .kg
            }
            if lowered.contains("酷我") || lowered.contains("kuwo") {
                return .kw
            }
            if lowered.contains("咪咕") || lowered.contains("migu") {
                return .mg
            }
            if lowered.contains("汽水") || lowered.contains("qishui") || lowered.contains("soda") {
                return .qs
            }
            return .custom(lowered)
        }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        self = PlatformCode.normalize(raw)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(code)
    }
}
