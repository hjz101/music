import Foundation

public struct RGBColor: Equatable, Hashable, Sendable {
    public let r: Double
    public let g: Double
    public let b: Double

    public init(r: Double, g: Double, b: Double) {
        self.r = min(1.0, max(0.0, r.isFinite ? r : 0.0))
        self.g = min(1.0, max(0.0, g.isFinite ? g : 0.0))
        self.b = min(1.0, max(0.0, b.isFinite ? b : 0.0))
    }
}

public struct DynamicArtworkPalette: Equatable, Sendable {
    public let primary: RGBColor
    public let secondary: RGBColor

    public init(primary: RGBColor, secondary: RGBColor) {
        self.primary = primary
        self.secondary = secondary
    }
}

/// Extracts contrast-clamped primary and secondary accent colors from an RGBA8 thumbnail bitmap.
public enum ArtworkPaletteExtractor {
    private struct HueBucket {
        var weight: Double = 0
        var sumR: Double = 0
        var sumG: Double = 0
        var sumB: Double = 0
        var sumSat: Double = 0
        var count: Int = 0
    }

    public static func extract(
        rgbaBytes: [UInt8],
        width: Int,
        height: Int,
        isPremultiplied: Bool = false
    ) -> DynamicArtworkPalette? {
        guard width > 0, height > 0 else { return nil }
        let pixelCount = width * height
        guard rgbaBytes.count >= pixelCount * 4 else { return nil }

        let bucketCount = 24
        var buckets = Array(repeating: HueBucket(), count: bucketCount)
        var fallbackR = 0.0
        var fallbackG = 0.0
        var fallbackB = 0.0
        var fallbackCount = 0

        for idx in 0..<pixelCount {
            let offset = idx * 4
            let a = Double(rgbaBytes[offset + 3]) / 255.0
            guard a >= 0.4 else { continue }

            let rawR = Double(rgbaBytes[offset]) / 255.0
            let rawG = Double(rgbaBytes[offset + 1]) / 255.0
            let rawB = Double(rgbaBytes[offset + 2]) / 255.0
            let r = (isPremultiplied && a < 1.0) ? min(1.0, rawR / a) : rawR
            let g = (isPremultiplied && a < 1.0) ? min(1.0, rawG / a) : rawG
            let b = (isPremultiplied && a < 1.0) ? min(1.0, rawB / a) : rawB

            fallbackR += r
            fallbackG += g
            fallbackB += b
            fallbackCount += 1

            let (h, s, l) = rgbToHSL(r: r, g: g, b: b)
            // Ignore washed-out highlights, near-black shadows, and pure grayscale for vibrant accents
            guard s >= 0.16, l >= 0.12, l <= 0.88 else { continue }

            let bucketIndex = min(bucketCount - 1, max(0, Int(floor(h * Double(bucketCount)))))
            let chromaScore = s * (1.0 - abs(2.0 * l - 1.0) * 0.65)
            buckets[bucketIndex].weight += chromaScore
            buckets[bucketIndex].sumR += r * chromaScore
            buckets[bucketIndex].sumG += g * chromaScore
            buckets[bucketIndex].sumB += b * chromaScore
            buckets[bucketIndex].sumSat += s
            buckets[bucketIndex].count += 1
        }

        let ranked = buckets.enumerated()
            .filter { $0.element.weight > 0 && $0.element.count > 0 }
            .sorted { $0.element.weight > $1.element.weight }

        if let best = ranked.first {
            let pR = best.element.sumR / best.element.weight
            let pG = best.element.sumG / best.element.weight
            let pB = best.element.sumB / best.element.weight
            let primary = normalizeAccent(r: pR, g: pG, b: pB)

            // Pick a distinct secondary bucket at least 2 hue slots (~30 deg) away
            let secondaryCandidate = ranked.dropFirst().first { entry in
                let rawDiff = abs(entry.offset - best.offset)
                let circularDiff = min(rawDiff, bucketCount - rawDiff)
                return circularDiff >= 2
            }

            let secondary: RGBColor
            if let sec = secondaryCandidate {
                let sR = sec.element.sumR / sec.element.weight
                let sG = sec.element.sumG / sec.element.weight
                let sB = sec.element.sumB / sec.element.weight
                secondary = normalizeAccent(r: sR, g: sG, b: sB)
            } else {
                // Harmonious analogous hue shift (+38 deg) for monochrome covers
                let (h, s, l) = rgbToHSL(r: primary.r, g: primary.g, b: primary.b)
                let shiftedH = (h + (38.0 / 360.0)).truncatingRemainder(dividingBy: 1.0)
                let (sr, sg, sb) = hslToRGB(h: shiftedH, s: min(0.85, max(0.48, s)), l: min(0.68, max(0.36, l)))
                secondary = RGBColor(r: sr, g: sg, b: sb)
            }
            return DynamicArtworkPalette(primary: primary, secondary: secondary)
        }

        // Monochrome / grayscale cover fallback: cool slate-indigo tint derived from luminance
        guard fallbackCount > 0 else { return nil }
        let avgLum = (0.299 * fallbackR + 0.587 * fallbackG + 0.114 * fallbackB) / Double(fallbackCount)
        let primaryL = min(0.62, max(0.42, avgLum))
        let (pr, pg, pb) = hslToRGB(h: 0.64, s: 0.48, l: primaryL)
        let (sr, sg, sb) = hslToRGB(h: 0.54, s: 0.52, l: min(0.66, primaryL + 0.08))
        return DynamicArtworkPalette(
            primary: RGBColor(r: pr, g: pg, b: pb),
            secondary: RGBColor(r: sr, g: sg, b: sb)
        )
    }

    private static func normalizeAccent(r: Double, g: Double, b: Double) -> RGBColor {
        let (h, s, l) = rgbToHSL(r: r, g: g, b: b)
        let clampedS = min(0.86, max(0.46, s))
        let clampedL = min(0.62, max(0.36, l))
        let (nr, ng, nb) = hslToRGB(h: h, s: clampedS, l: clampedL)
        return RGBColor(r: nr, g: ng, b: nb)
    }

    public static func rgbToHSL(r: Double, g: Double, b: Double) -> (h: Double, s: Double, l: Double) {
        let maxC = max(r, max(g, b))
        let minC = min(r, min(g, b))
        let delta = maxC - minC
        let l = (maxC + minC) * 0.5

        guard delta > 1e-6 else { return (0, 0, l) }
        let s = delta / (1.0 - abs(2.0 * l - 1.0))

        var h: Double
        if maxC == r {
            h = ((g - b) / delta).truncatingRemainder(dividingBy: 6.0)
        } else if maxC == g {
            h = (b - r) / delta + 2.0
        } else {
            h = (r - g) / delta + 4.0
        }
        h /= 6.0
        if h < 0 { h += 1.0 }
        return (h, min(1.0, max(0.0, s)), min(1.0, max(0.0, l)))
    }

    public static func hslToRGB(h: Double, s: Double, l: Double) -> (r: Double, g: Double, b: Double) {
        let c = (1.0 - abs(2.0 * l - 1.0)) * s
        let hp = h * 6.0
        let x = c * (1.0 - abs(hp.truncatingRemainder(dividingBy: 2.0) - 1.0))
        let m = l - c * 0.5

        let (r1, g1, b1): (Double, Double, Double)
        switch hp {
        case 0..<1: (r1, g1, b1) = (c, x, 0)
        case 1..<2: (r1, g1, b1) = (x, c, 0)
        case 2..<3: (r1, g1, b1) = (0, c, x)
        case 3..<4: (r1, g1, b1) = (0, x, c)
        case 4..<5: (r1, g1, b1) = (x, 0, c)
        default:    (r1, g1, b1) = (c, 0, x)
        }
        return (r1 + m, g1 + m, b1 + m)
    }
}
