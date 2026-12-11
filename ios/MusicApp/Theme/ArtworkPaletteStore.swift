import CoreGraphics
import Foundation
import ImageIO
import MusicCore
import Observation
import SwiftUI

extension RGBColor {
    var swiftUIColor: Color {
        Color(red: r, green: g, blue: b)
    }
}

@Observable
@MainActor
final class ArtworkPaletteStore {
    private(set) var activePalette: DynamicArtworkPalette?

    private var cache: [String: DynamicArtworkPalette] = [:]
    private var cacheOrder: [String] = []
    private let maxCacheEntries = 32
    private var currentURLKey: String?
    private var fetchTask: Task<Void, Never>?

    func update(for url: URL?, enabled: Bool) {
        guard enabled, let url else {
            fetchTask?.cancel()
            fetchTask = nil
            currentURLKey = nil
            activePalette = nil
            return
        }

        let key = url.absoluteString
        if currentURLKey == key, activePalette != nil {
            return
        }
        currentURLKey = key

        if let cached = cache[key] {
            fetchTask?.cancel()
            fetchTask = nil
            activePalette = cached
            return
        }

        fetchTask?.cancel()
        fetchTask = Task.detached(priority: .utility) { [weak self] in
            let extracted = await Self.extractPalette(from: url)
            guard !Task.isCancelled else { return }
            await MainActor.run { [weak self] in
                guard let self, self.currentURLKey == key else { return }
                if let extracted {
                    self.storeInCache(extracted, forKey: key)
                    withAnimation(.easeInOut(duration: 0.45)) {
                        self.activePalette = extracted
                    }
                } else {
                    self.activePalette = nil
                }
            }
        }
    }

    private func storeInCache(_ palette: DynamicArtworkPalette, forKey key: String) {
        cache[key] = palette
        cacheOrder.removeAll { $0 == key }
        cacheOrder.append(key)
        while cacheOrder.count > maxCacheEntries {
            let evicted = cacheOrder.removeFirst()
            cache.removeValue(forKey: evicted)
        }
    }

    private nonisolated static func extractPalette(from url: URL) async -> DynamicArtworkPalette? {
        let data: Data?
        if url.isFileURL {
            guard isAllowedLocalCoverURL(url) else { return nil }
            data = try? Data(contentsOf: url)
        } else if let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http" {
            data = await fetchBoundedData(from: url, maxBytes: 4 * 1024 * 1024)
        } else {
            return nil
        }

        guard let data, !data.isEmpty else { return nil }
        return decodeAndExtractPalette(from: data)
    }

    private nonisolated static func decodeAndExtractPalette(from data: Data) -> DynamicArtworkPalette? {
        let sourceOpts: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOpts as CFDictionary) else {
            return nil
        }
        let sampleSize = 24
        let thumbOpts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: false,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: sampleSize
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOpts as CFDictionary) else {
            return nil
        }

        let width = sampleSize
        let height = sampleSize
        var rgba = [UInt8](repeating: 0, count: width * height * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue

        let drawn = rgba.withUnsafeMutableBytes { rawPtr -> Bool in
            guard let base = rawPtr.baseAddress,
                  let ctx = CGContext(
                    data: base,
                    width: width,
                    height: height,
                    bitsPerComponent: 8,
                    bytesPerRow: width * 4,
                    space: colorSpace,
                    bitmapInfo: bitmapInfo
                  ) else {
                return false
            }
            ctx.interpolationQuality = .low
            ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        return ArtworkPaletteExtractor.extract(rgbaBytes: rgba, width: width, height: height)
    }

    private nonisolated static func fetchBoundedData(from url: URL, maxBytes: Int) async -> Data? {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 8
        cfg.timeoutIntervalForResource = 12
        let session = URLSession(configuration: cfg)
        defer { session.finishTasksAndInvalidate() }
        do {
            let (bytes, response) = try await session.bytes(from: url)
            guard let http = response as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode) else {
                return nil
            }
            if http.expectedContentLength > 0, http.expectedContentLength > Int64(maxBytes) {
                return nil
            }
            var buffer = Data()
            for try await byte in bytes {
                if Task.isCancelled { return nil }
                if buffer.count >= maxBytes { return nil }
                buffer.append(byte)
            }
            return buffer
        } catch {
            return nil
        }
    }

    private nonisolated static func isAllowedLocalCoverURL(_ url: URL) -> Bool {
        let canonical = url.standardizedFileURL.resolvingSymlinksInPath().path
        let allowedRoots: [URL] = [
            FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first,
            FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
        ].compactMap { $0 }
        return allowedRoots.contains { root in
            let rootPath = root.standardizedFileURL.resolvingSymlinksInPath().path
            return canonical == rootPath || canonical.hasPrefix(rootPath + "/")
        }
    }
}
