import Foundation

public struct AutoEQProfile: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let brand: String
    public let model: String
    public let category: String
    public let preampDB: Double
    /// 10-band gains aligned to EqualizerSettings.tenBandFrequencies
    /// [31, 62, 125, 250, 500, 1000, 2000, 4000, 8000, 16000] Hz
    public let tenBandGains: [Double]
    public let matchKeywords: [String]
    public let isCustom: Bool

    public init(
        id: String,
        brand: String,
        model: String,
        category: String = "耳机",
        preampDB: Double = 0,
        tenBandGains: [Double],
        matchKeywords: [String] = [],
        isCustom: Bool = false
    ) {
        self.id = id
        self.brand = brand
        self.model = model
        self.category = category
        self.preampDB = EqualizerSettings.normalizedPreamp(preampDB)
        self.tenBandGains = EqualizerSettings.normalizedTenBandGains(tenBandGains)
        self.matchKeywords = matchKeywords
        self.isCustom = isCustom
    }

    public var displayName: String {
        brand.isEmpty ? model : "\(brand) \(model)"
    }

    public func apply(to base: EqualizerSettings) -> EqualizerSettings {
        var next = base
        next.isEnabled = true
        next.use10BandMode = true
        next.preset = .custom
        next.headphoneProfile = .none
        next.preampGainDB = preampDB
        next.tenBandGainsDB = EqualizerSettings.normalizedTenBandGains(tenBandGains)
        return next
    }
}

public enum AutoEQParser {
    private static let targetBands: [Double] = [31, 62, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]

    public struct ParametricFilter: Sendable {
        public enum Kind: String, Sendable {
            case peaking = "PK"
            case lowShelf = "LSC"
            case highShelf = "HSC"
        }
        public let kind: Kind
        public let freq: Double
        public let gainDB: Double
        public let q: Double
    }

    /// Parses either AutoEQ GraphicEQ (`GraphicEQ: 25 -1.2; 31.5 -0.8; ...`)
    /// or EqualizerAPO ParametricEQ (`Preamp: -4.2 dB` + `Filter 1: ON PK Fc 105 Hz Gain -3.1 dB Q 0.70`).
    public static func parse(_ text: String, name: String, brand: String = "导入") -> AutoEQProfile? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let preamp = parsePreamp(in: trimmed)

        // 1. Try GraphicEQ line
        if let graphicRange = trimmed.range(of: "GraphicEQ:", options: .caseInsensitive) {
            let tail = String(trimmed[graphicRange.upperBound...])
            let firstLine = tail.components(separatedBy: .newlines).first ?? tail
            var points: [(freq: Double, gain: Double)] = []
            for pair in firstLine.split(separator: ";") {
                let parts = pair.split(whereSeparator: { $0 == " " || $0 == "\t" })
                if parts.count >= 2,
                   let f = Double(parts[0]), f > 0,
                   let g = Double(parts[1]), g.isFinite {
                    points.append((f, g))
                }
            }
            if points.count >= 3 {
                points.sort { $0.freq < $1.freq }
                let sampled = targetBands.map { sampleGraphicEQ(freq: $0, points: points) }
                let autoPreamp = preamp ?? recommendedPreamp(for: sampled)
                return AutoEQProfile(
                    id: "custom-\(UUID().uuidString.prefix(8))",
                    brand: brand,
                    model: name.isEmpty ? "自定义 AutoEQ" : name,
                    category: "GraphicEQ 导入",
                    preampDB: autoPreamp,
                    tenBandGains: sampled,
                    matchKeywords: [name.lowercased()],
                    isCustom: true
                )
            }
        }

        // 2. Try EqualizerAPO ParametricEQ lines
        var filters: [ParametricFilter] = []
        for rawLine in trimmed.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard line.lowercased().hasPrefix("filter") else { continue }
            if let filter = parseParametricLine(line) {
                filters.append(filter)
            }
        }
        guard !filters.isEmpty else { return nil }

        let sampled = targetBands.map { f -> Double in
            var totalDB = 0.0
            for filter in filters {
                totalDB += evaluateFilterResponseDB(filter, atFreq: f, sampleRate: 48000)
            }
            return max(-12.0, min(12.0, (totalDB * 10).rounded() / 10))
        }
        let autoPreamp = preamp ?? recommendedPreamp(for: sampled)
        return AutoEQProfile(
            id: "custom-\(UUID().uuidString.prefix(8))",
            brand: brand,
            model: name.isEmpty ? "自定义参数 EQ" : name,
            category: "ParametricEQ 导入",
            preampDB: autoPreamp,
            tenBandGains: sampled,
            matchKeywords: [name.lowercased()],
            isCustom: true
        )
    }

    private static func parsePreamp(in text: String) -> Double? {
        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.lowercased().hasPrefix("preamp:") {
                let valuePart = line.dropFirst("preamp:".count)
                    .replacingOccurrences(of: "dB", with: "", options: .caseInsensitive)
                    .trimmingCharacters(in: .whitespaces)
                if let val = Double(valuePart), val.isFinite {
                    return EqualizerSettings.normalizedPreamp(val)
                }
            }
        }
        return nil
    }

    private static func parseParametricLine(_ line: String) -> ParametricFilter? {
        let tokens = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
        guard tokens.contains(where: { $0.uppercased() == "ON" }) else { return nil }

        var kind: ParametricFilter.Kind = .peaking
        for token in tokens {
            switch token.uppercased() {
            case "PK", "PEQ": kind = .peaking
            case "LSC", "LS", "LSQ": kind = .lowShelf
            case "HSC", "HS", "HSQ": kind = .highShelf
            default: break
            }
        }

        func valueAfter(_ key: String) -> Double? {
            guard let idx = tokens.firstIndex(where: { $0.caseInsensitiveCompare(key) == .orderedSame }),
                  idx + 1 < tokens.count else { return nil }
            let raw = tokens[idx + 1]
                .replacingOccurrences(of: "Hz", with: "", options: .caseInsensitive)
                .replacingOccurrences(of: "dB", with: "", options: .caseInsensitive)
            return Double(raw)
        }

        guard let fc = valueAfter("Fc"), fc > 10, fc < 24000,
              let gain = valueAfter("Gain"), gain.isFinite else {
            return nil
        }
        let q = max(0.1, min(18.0, valueAfter("Q") ?? 0.707))
        return ParametricFilter(kind: kind, freq: fc, gainDB: gain, q: q)
    }

    private static func sampleGraphicEQ(freq: Double, points: [(freq: Double, gain: Double)]) -> Double {
        guard let first = points.first, let last = points.last else { return 0 }
        if freq <= first.freq { return max(-12, min(12, first.gain)) }
        if freq >= last.freq { return max(-12, min(12, last.gain)) }
        let logTarget = log2(freq)
        for idx in 0..<(points.count - 1) {
            let p0 = points[idx]
            let p1 = points[idx + 1]
            if freq >= p0.freq && freq <= p1.freq {
                let l0 = log2(p0.freq)
                let l1 = log2(p1.freq)
                let t = (l1 > l0) ? ((logTarget - l0) / (l1 - l0)) : 0
                let interp = p0.gain + (p1.gain - p0.gain) * t
                return max(-12.0, min(12.0, (interp * 10).rounded() / 10))
            }
        }
        return 0
    }

    /// Evaluates RBJ biquad magnitude response |H(e^{jω})| in dB at frequency `atFreq`.
    private static func evaluateFilterResponseDB(
        _ filter: ParametricFilter,
        atFreq freq: Double,
        sampleRate fs: Double
    ) -> Double {
        let aAmp = pow(10.0, filter.gainDB / 40.0)
        let w0 = 2.0 * Double.pi * filter.freq / fs
        let cosW0 = cos(w0)
        let sinW0 = sin(w0)
        let alpha = sinW0 / (2.0 * max(0.1, filter.q))

        let b0, b1, b2, a0, a1, a2: Double
        switch filter.kind {
        case .peaking:
            b0 = 1 + alpha * aAmp
            b1 = -2 * cosW0
            b2 = 1 - alpha * aAmp
            a0 = 1 + alpha / aAmp
            a1 = -2 * cosW0
            a2 = 1 - alpha / aAmp
        case .lowShelf:
            let twoSqrtAAlpha = 2 * sqrt(aAmp) * alpha
            b0 = aAmp * ((aAmp + 1) - (aAmp - 1) * cosW0 + twoSqrtAAlpha)
            b1 = 2 * aAmp * ((aAmp - 1) - (aAmp + 1) * cosW0)
            b2 = aAmp * ((aAmp + 1) - (aAmp - 1) * cosW0 - twoSqrtAAlpha)
            a0 = (aAmp + 1) + (aAmp - 1) * cosW0 + twoSqrtAAlpha
            a1 = -2 * ((aAmp - 1) + (aAmp + 1) * cosW0)
            a2 = (aAmp + 1) + (aAmp - 1) * cosW0 - twoSqrtAAlpha
        case .highShelf:
            let twoSqrtAAlpha = 2 * sqrt(aAmp) * alpha
            b0 = aAmp * ((aAmp + 1) + (aAmp - 1) * cosW0 + twoSqrtAAlpha)
            b1 = -2 * aAmp * ((aAmp - 1) + (aAmp + 1) * cosW0)
            b2 = aAmp * ((aAmp + 1) + (aAmp - 1) * cosW0 - twoSqrtAAlpha)
            a0 = (aAmp + 1) - (aAmp - 1) * cosW0 + twoSqrtAAlpha
            a1 = 2 * ((aAmp - 1) - (aAmp + 1) * cosW0)
            a2 = (aAmp + 1) - (aAmp - 1) * cosW0 - twoSqrtAAlpha
        }

        let w = 2.0 * Double.pi * freq / fs
        let cosW = cos(w)
        let sinW = sin(w)
        let cos2W = cos(2 * w)
        let sin2W = sin(2 * w)

        let numRe = b0 + b1 * cosW + b2 * cos2W
        let numIm = -b1 * sinW - b2 * sin2W
        let denRe = a0 + a1 * cosW + a2 * cos2W
        let denIm = -a1 * sinW - a2 * sin2W

        let numMagSq = numRe * numRe + numIm * numIm
        let denMagSq = max(1e-18, denRe * denRe + denIm * denIm)
        return 10.0 * log10(max(1e-18, numMagSq / denMagSq))
    }

    private static func recommendedPreamp(for gains: [Double]) -> Double {
        let peak = gains.max() ?? 0
        guard peak > 0 else { return 0 }
        return EqualizerSettings.normalizedPreamp(-min(peak, 9.0))
    }
}

public enum AutoEQCatalog {
    /// Curated Harman-target 10-band compensation profiles for popular headphones & IEMs.
    public static let builtInProfiles: [AutoEQProfile] = [
        // Apple
        AutoEQProfile(id: "apple-airpods-pro-2", brand: "Apple", model: "AirPods Pro 2", category: "TWS 入耳", preampDB: -2.4, tenBandGains: [0.8, 0.4, -1.2, -1.5, -0.4, 0.9, 2.1, 1.4, -0.8, 1.8], matchKeywords: ["airpods pro 2", "airpods pro (2"]),
        AutoEQProfile(id: "apple-airpods-pro-1", brand: "Apple", model: "AirPods Pro (1代)", category: "TWS 入耳", preampDB: -3.2, tenBandGains: [2.4, 1.5, -0.6, -1.2, -0.5, 0.8, 2.8, 1.9, -1.4, 2.2], matchKeywords: ["airpods pro"]),
        AutoEQProfile(id: "apple-airpods-max", brand: "Apple", model: "AirPods Max", category: "头戴降噪", preampDB: -3.8, tenBandGains: [0.2, -0.5, -1.4, -0.8, 0.6, 1.2, 2.6, 3.5, 0.4, 2.0], matchKeywords: ["airpods max"]),
        AutoEQProfile(id: "apple-airpods-4", brand: "Apple", model: "AirPods 4", category: "半入耳", preampDB: -4.2, tenBandGains: [3.8, 2.6, 0.8, -1.2, -0.8, 0.6, 2.4, 1.5, -1.0, 2.2], matchKeywords: ["airpods 4"]),
        AutoEQProfile(id: "apple-airpods-3", brand: "Apple", model: "AirPods 3", category: "半入耳", preampDB: -4.5, tenBandGains: [4.2, 2.8, 0.4, -1.6, -0.9, 0.5, 2.1, 1.8, -1.2, 2.6], matchKeywords: ["airpods 3", "airpods (3"]),
        AutoEQProfile(id: "apple-earpods", brand: "Apple", model: "EarPods", category: "平头有线", preampDB: -4.8, tenBandGains: [4.6, 3.2, 0.2, -2.0, -1.4, 0.4, 2.4, 2.2, -1.6, 2.8], matchKeywords: ["earpods"]),
        // Sony
        AutoEQProfile(id: "sony-wh1000xm5", brand: "Sony", model: "WH-1000XM5", category: "头戴降噪", preampDB: -3.4, tenBandGains: [-1.4, -2.6, -3.2, -1.8, 0.8, 1.4, 2.8, 3.2, 0.5, 2.4], matchKeywords: ["wh-1000xm5", "xm5"]),
        AutoEQProfile(id: "sony-wh1000xm4", brand: "Sony", model: "WH-1000XM4", category: "头戴降噪", preampDB: -3.8, tenBandGains: [-2.0, -3.2, -3.8, -2.2, 0.9, 1.8, 3.1, 3.5, -0.4, 2.2], matchKeywords: ["wh-1000xm4", "xm4"]),
        AutoEQProfile(id: "sony-wf1000xm5", brand: "Sony", model: "WF-1000XM5", category: "TWS 入耳", preampDB: -3.0, tenBandGains: [-0.8, -1.4, -1.8, -0.6, 0.5, 1.2, 2.4, 2.8, 0.8, 2.0], matchKeywords: ["wf-1000xm5"]),
        AutoEQProfile(id: "sony-wf1000xm4", brand: "Sony", model: "WF-1000XM4", category: "TWS 入耳", preampDB: -3.6, tenBandGains: [-1.2, -1.6, -2.0, -0.8, 0.4, 1.0, 2.6, 3.4, 1.6, 2.8], matchKeywords: ["wf-1000xm4"]),
        AutoEQProfile(id: "sony-ier-m9", brand: "Sony", model: "IER-M9", category: "专业监听 IEM", preampDB: -2.2, tenBandGains: [0.4, -0.2, -0.8, -0.4, 0.2, 0.8, 1.8, 2.0, -0.4, 1.2], matchKeywords: ["ier-m9"]),
        // Sennheiser
        AutoEQProfile(id: "sennheiser-hd600", brand: "Sennheiser", model: "HD 600", category: "开放头戴", preampDB: -4.2, tenBandGains: [4.2, 2.4, -0.4, -1.0, -0.4, 0.0, 0.4, -0.8, 0.6, 1.8], matchKeywords: ["hd 600", "hd600"]),
        AutoEQProfile(id: "sennheiser-hd650", brand: "Sennheiser", model: "HD 650 / HD 6XX", category: "开放头戴", preampDB: -4.5, tenBandGains: [4.5, 2.2, -1.0, -1.4, -0.4, 0.2, 0.9, 0.4, 1.2, 2.0], matchKeywords: ["hd 650", "hd650", "hd 6xx"]),
        AutoEQProfile(id: "sennheiser-hd800s", brand: "Sennheiser", model: "HD 800 S", category: "旗舰开放", preampDB: -4.8, tenBandGains: [4.8, 2.8, 0.4, -0.8, -0.4, 0.6, 2.4, -1.8, -2.2, 0.4], matchKeywords: ["hd 800", "hd800"]),
        AutoEQProfile(id: "sennheiser-ie600", brand: "Sennheiser", model: "IE 600", category: "动圈 IEM", preampDB: -2.0, tenBandGains: [-0.6, -0.8, -0.4, 0.2, 0.4, 0.6, 1.4, -1.2, -2.0, 0.8], matchKeywords: ["ie 600", "ie600"]),
        AutoEQProfile(id: "sennheiser-ie200", brand: "Sennheiser", model: "IE 200", category: "动圈 IEM", preampDB: -2.6, tenBandGains: [1.6, 0.8, -0.6, -0.4, 0.2, 0.8, 2.2, -0.6, -1.4, 1.4], matchKeywords: ["ie 200", "ie200"]),
        AutoEQProfile(id: "sennheiser-momentum-4", brand: "Sennheiser", model: "Momentum 4", category: "头戴降噪", preampDB: -3.2, tenBandGains: [-2.4, -2.8, -2.2, -0.8, 0.8, 1.4, 2.8, 1.8, -0.6, 1.6], matchKeywords: ["momentum 4"]),
        // Bose
        AutoEQProfile(id: "bose-qc-ultra", brand: "Bose", model: "QuietComfort Ultra", category: "头戴降噪", preampDB: -3.0, tenBandGains: [-1.4, -2.0, -2.4, -1.0, 0.8, 1.2, 2.4, 2.6, -0.8, 1.8], matchKeywords: ["qc ultra", "quietcomfort ultra"]),
        AutoEQProfile(id: "bose-qc45", brand: "Bose", model: "QuietComfort 45", category: "头戴降噪", preampDB: -2.8, tenBandGains: [-0.6, -1.2, -1.8, -0.8, 0.6, 1.4, 2.2, 0.8, -2.2, 1.2], matchKeywords: ["qc45", "quietcomfort 45"]),
        // Beats
        AutoEQProfile(id: "beats-studio-pro", brand: "Beats", model: "Studio Pro", category: "头戴降噪", preampDB: -2.6, tenBandGains: [-0.4, -1.2, -1.6, -0.8, 0.4, 1.2, 2.0, 2.2, 0.2, 1.6], matchKeywords: ["beats studio pro"]),
        AutoEQProfile(id: "beats-fit-pro", brand: "Beats", model: "Fit Pro", category: "运动 TWS", preampDB: -2.4, tenBandGains: [-0.8, -1.4, -1.6, -0.6, 0.4, 1.0, 2.0, 1.6, -0.8, 1.8], matchKeywords: ["beats fit pro"]),
        // Moondrop
        AutoEQProfile(id: "moondrop-blessing-3", brand: "水月雨", model: "Blessing 3", category: "圈铁 IEM", preampDB: -2.0, tenBandGains: [1.6, 0.8, 0.2, 0.0, -0.2, 0.0, -0.4, -0.8, -1.0, 1.0], matchKeywords: ["blessing 3"]),
        AutoEQProfile(id: "moondrop-aria", brand: "水月雨", model: "Aria / Aria 2", category: "动圈 IEM", preampDB: -1.8, tenBandGains: [0.4, 0.2, -0.4, -0.2, 0.2, 0.4, 0.6, -0.8, -1.2, 1.4], matchKeywords: ["aria"]),
        AutoEQProfile(id: "moondrop-chu-2", brand: "水月雨", model: "竹 Chu II", category: "入门动圈", preampDB: -1.8, tenBandGains: [-0.4, -0.6, -0.4, 0.2, 0.4, 0.4, 0.6, -0.6, -1.4, 1.2], matchKeywords: ["chu 2", "chu ii"]),
        AutoEQProfile(id: "moondrop-kato", brand: "水月雨", model: "KATO", category: "动圈 IEM", preampDB: -1.6, tenBandGains: [0.8, 0.4, -0.2, 0.0, 0.0, 0.2, 0.4, -0.6, -1.0, 1.2], matchKeywords: ["kato"]),
        // Samsung / Huawei / Nothing
        AutoEQProfile(id: "samsung-buds2-pro", brand: "Samsung", model: "Galaxy Buds2 Pro", category: "TWS 入耳", preampDB: -2.0, tenBandGains: [-0.4, -0.8, -0.6, 0.2, 0.4, 0.4, 0.8, -1.4, -2.0, 0.8], matchKeywords: ["buds2 pro", "buds 2 pro"]),
        AutoEQProfile(id: "samsung-buds3-pro", brand: "Samsung", model: "Galaxy Buds3 Pro", category: "TWS 入耳", preampDB: -2.2, tenBandGains: [-0.6, -1.2, -1.0, 0.0, 0.4, 0.6, 1.4, -0.8, -1.6, 1.0], matchKeywords: ["buds3 pro", "buds 3 pro"]),
        AutoEQProfile(id: "huawei-freebuds-pro-3", brand: "华为", model: "FreeBuds Pro 3", category: "TWS 入耳", preampDB: -2.6, tenBandGains: [-1.0, -1.4, -1.2, -0.4, 0.6, 1.0, 2.0, 1.2, -1.0, 1.4], matchKeywords: ["freebuds pro 3"]),
        AutoEQProfile(id: "nothing-ear", brand: "Nothing", model: "Ear (2024)", category: "TWS 入耳", preampDB: -2.8, tenBandGains: [-1.4, -1.8, -1.4, -0.4, 0.6, 1.0, 2.2, 0.8, -1.2, 1.4], matchKeywords: ["nothing ear"]),
        // Studio / Hi-Fi classics
        AutoEQProfile(id: "ath-m50x", brand: "Audio-Technica", model: "ATH-M50x", category: "监听头戴", preampDB: -2.8, tenBandGains: [-1.2, -1.8, -2.0, 0.4, 0.8, 0.6, 1.8, -1.2, -1.6, 1.4], matchKeywords: ["m50x"]),
        AutoEQProfile(id: "beyer-dt770-pro", brand: "Beyerdynamic", model: "DT 770 Pro (80Ω)", category: "封闭监听", preampDB: -3.2, tenBandGains: [0.4, -0.6, -1.0, 1.4, 0.8, 0.2, 1.2, -1.6, -3.6, 0.6], matchKeywords: ["dt 770", "dt770"]),
        AutoEQProfile(id: "beyer-dt990-pro", brand: "Beyerdynamic", model: "DT 990 Pro (250Ω)", category: "开放监听", preampDB: -4.0, tenBandGains: [3.2, 0.6, -2.2, -1.4, 0.4, 0.8, 1.8, -1.4, -4.6, -0.8], matchKeywords: ["dt 990", "dt990"]),
        AutoEQProfile(id: "shure-se215", brand: "Shure", model: "SE215", category: "舞台监听", preampDB: -4.2, tenBandGains: [-0.8, -1.6, -2.4, -1.2, 0.4, 1.2, 2.8, 3.6, 2.4, 3.8], matchKeywords: ["se215"]),
        AutoEQProfile(id: "koss-porta-pro", brand: "Koss", model: "Porta Pro", category: "复古便携", preampDB: -4.4, tenBandGains: [1.6, -1.4, -3.4, -2.4, 0.0, 1.2, 3.0, 3.8, 1.2, 3.0], matchKeywords: ["porta pro"]),
        AutoEQProfile(id: "final-e3000", brand: "Final", model: "E3000", category: "动圈 IEM", preampDB: -3.2, tenBandGains: [-0.8, -1.6, -2.2, -1.0, 0.4, 1.2, 2.6, 1.8, -0.4, 1.4], matchKeywords: ["e3000"]),
        AutoEQProfile(id: "truthear-hexa", brand: "Truthear", model: "HEXA", category: "圈铁 IEM", preampDB: -2.0, tenBandGains: [1.8, 0.8, -0.2, -0.2, 0.0, 0.2, 0.4, -0.6, -1.2, 0.8], matchKeywords: ["hexa"]),
    ]

    public static func matchConnectedDevice(_ deviceName: String, customProfiles: [AutoEQProfile] = []) -> AutoEQProfile? {
        let lower = deviceName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !lower.isEmpty else { return nil }
        let all = customProfiles + builtInProfiles
        // Match longest keyword first so "AirPods Pro 2" beats "AirPods Pro"
        var best: (profile: AutoEQProfile, score: Int)?
        for profile in all {
            for kw in profile.matchKeywords where !kw.isEmpty {
                if lower.contains(kw.lowercased()) {
                    let score = kw.count
                    if best == nil || score > best!.score {
                        best = (profile, score)
                    }
                }
            }
            if lower.contains(profile.model.lowercased()) {
                let score = profile.model.count + 2
                if best == nil || score > best!.score {
                    best = (profile, score)
                }
            }
        }
        return best?.profile
    }
}

public final class CustomAutoEQStore: @unchecked Sendable {
    private let defaults: UserDefaults
    private let storageKey = "musicapp.autoeq.custom.v1"

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func loadAll() -> [AutoEQProfile] {
        guard let data = defaults.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode([AutoEQProfile].self, from: data) else {
            return []
        }
        return decoded
    }

    public func save(_ profile: AutoEQProfile) {
        var list = loadAll().filter { $0.id != profile.id }
        list.insert(profile, at: 0)
        if let data = try? JSONEncoder().encode(list) {
            defaults.set(data, forKey: storageKey)
        }
    }

    public func remove(id: String) {
        let list = loadAll().filter { $0.id != id }
        if let data = try? JSONEncoder().encode(list) {
            defaults.set(data, forKey: storageKey)
        }
    }
}
