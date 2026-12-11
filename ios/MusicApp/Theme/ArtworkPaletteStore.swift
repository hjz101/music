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
    private var failedAttempts: [String: Date] = [:]
    private let maxCacheEntries = 32
    private let failureRetryCooldown: TimeInterval = 120.0
    private var currentCacheKey: String?
    private var fetchTask: Task<Void, Never>?

    func update(for url: URL?, enabled: Bool) {
        guard enabled, let url else {
            fetchTask?.cancel()
            fetchTask = nil
            currentCacheKey = nil
            activePalette = nil
            return
        }

        let key = Self.cacheKey(for: url)
        if currentCacheKey == key {
            // Avoid re-downloading failing/unextractable artwork every 15s presentation tick.
            if activePalette != nil || fetchTask != nil {
                return
            }
            if let lastFail = failedAttempts[key],
               Date().timeIntervalSince(lastFail) < failureRetryCooldown {
                return
            }
        }
        currentCacheKey = key

        if let cached = cache[key] {
            fetchTask?.cancel()
            fetchTask = nil
            activePalette = cached
            return
        }

        if let lastFail = failedAttempts[key],
           Date().timeIntervalSince(lastFail) < failureRetryCooldown {
            fetchTask?.cancel()
            fetchTask = nil
            activePalette = nil
            return
        }

        fetchTask?.cancel()
        fetchTask = Task.detached(priority: .utility) { [weak self] in
            let extracted = await Self.extractPalette(from: url)
            guard !Task.isCancelled else { return }
            await MainActor.run { [weak self] in
                guard let self, self.currentCacheKey == key else { return }
                self.fetchTask = nil
                if let extracted {
                    self.failedAttempts.removeValue(forKey: key)
                    self.storeInCache(extracted, forKey: key)
                    withAnimation(.easeInOut(duration: 0.45)) {
                        self.activePalette = extracted
                    }
                } else {
                    self.failedAttempts[key] = Date()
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

    private static func cacheKey(for url: URL) -> String {
        guard url.isFileURL else { return url.absoluteString }
        if let vals = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]) {
            let mtime = vals.contentModificationDate?.timeIntervalSinceReferenceDate ?? 0
            let size = vals.fileSize ?? 0
            return "\(url.absoluteString)#\(Int64(mtime * 1000))#\(size)"
        }
        return url.absoluteString
    }

    private nonisolated static func extractPalette(from url: URL) async -> DynamicArtworkPalette? {
        let data: Data?
        if url.isFileURL {
            guard isAllowedLocalCoverURL(url) else { return nil }
            data = try? Data(contentsOf: url)
        } else if let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http" {
            // Reuse URLSessionHTTPBridgeClient for chunked streaming byte cap & redirect security.
            let client = URLSessionHTTPBridgeClient()
            let request = HTTPBridgeRequest(
                url: url,
                method: "GET",
                timeoutSeconds: 10,
                followMax: 3,
                maxResponseBytes: 4 * 1024 * 1024
            )
            if let response = try? await client.send(request),
               (200..<300).contains(response.statusCode),
               !response.bodyData.isEmpty {
                data = response.bodyData
            } else {
                data = nil
            }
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
        return ArtworkPaletteExtractor.extract(
            rgbaBytes: rgba,
            width: width,
            height: height,
            isPremultiplied: true
        )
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
