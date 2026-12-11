import Foundation
import Testing
@testable import MusicCore

@Suite("M11.1 Dynamic Artwork Palette Extractor")
struct M11PaletteTests {
    private func makeSolidRGBA(r: UInt8, g: UInt8, b: UInt8, a: UInt8 = 255, count: Int = 16) -> [UInt8] {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(count * 4)
        for _ in 0..<count {
            bytes.append(contentsOf: [r, g, b, a])
        }
        return bytes
    }

    @Test("Extracts vibrant primary and distinct secondary color with clamped contrast luminance")
    func extractsVibrantPaletteAndClampsLuminance() throws {
        // Half warm crimson, half teal-blue
        let redHalf = makeSolidRGBA(r: 230, g: 45, b: 60, count: 32)
        let tealHalf = makeSolidRGBA(r: 25, g: 190, b: 185, count: 32)
        let combined = redHalf + tealHalf

        let palette = try #require(ArtworkPaletteExtractor.extract(rgbaBytes: combined, width: 8, height: 8))
        let (_, pSat, pLum) = ArtworkPaletteExtractor.rgbToHSL(r: palette.primary.r, g: palette.primary.g, b: palette.primary.b)
        let (_, sSat, sLum) = ArtworkPaletteExtractor.rgbToHSL(r: palette.secondary.r, g: palette.secondary.g, b: palette.secondary.b)

        #expect(pSat >= 0.45 && pSat <= 0.87)
        #expect(pLum >= 0.35 && pLum <= 0.63)
        #expect(sSat >= 0.45 && sSat <= 0.87)
        #expect(sLum >= 0.35 && sLum <= 0.63)
        #expect(palette.primary != palette.secondary)
    }

    @Test("Grayscale cover falls back cleanly to balanced cool indigo palette; transparent/invalid returns nil")
    func grayscaleFallbackAndInvalidInputs() throws {
        let gray = makeSolidRGBA(r: 140, g: 140, b: 140, count: 16)
        let palette = try #require(ArtworkPaletteExtractor.extract(rgbaBytes: gray, width: 4, height: 4))
        #expect(palette.primary.b > palette.primary.r)

        let transparent = makeSolidRGBA(r: 255, g: 0, b: 0, a: 0, count: 16)
        #expect(ArtworkPaletteExtractor.extract(rgbaBytes: transparent, width: 4, height: 4) == nil)
        #expect(ArtworkPaletteExtractor.extract(rgbaBytes: [], width: 0, height: 0) == nil)
    }

    @Test("Premultiplied semi-transparent RGBA un-premultiplies to match straight RGBA")
    func premultipliedUnpremultiplicationMatchesStraight() throws {
        // Straight vivid orange (240, 120, 20) at alpha 50% (128): premultiplied bytes are (120, 60, 10, 128)
        let straight = makeSolidRGBA(r: 240, g: 120, b: 20, a: 128, count: 16)
        let premul = makeSolidRGBA(r: 120, g: 60, b: 10, a: 128, count: 16)

        let straightPalette = try #require(ArtworkPaletteExtractor.extract(rgbaBytes: straight, width: 4, height: 4, isPremultiplied: false))
        let premulPalette = try #require(ArtworkPaletteExtractor.extract(rgbaBytes: premul, width: 4, height: 4, isPremultiplied: true))

        #expect(abs(straightPalette.primary.r - premulPalette.primary.r) < 0.03)
        #expect(abs(straightPalette.primary.g - premulPalette.primary.g) < 0.03)
        #expect(abs(straightPalette.primary.b - premulPalette.primary.b) < 0.03)
    }
}
