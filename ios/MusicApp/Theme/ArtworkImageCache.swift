import Foundation
import MusicCore
import ImageIO
import UIKit

/// Bounded decoded-image cache with off-main-thread ImageIO downsampling and in-flight request deduplication.
@MainActor
final class ArtworkImageCache {
    static let shared = ArtworkImageCache()

    private let memoryCache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 400
        cache.totalCostLimit = 48 * 1024 * 1024
        return cache
    }()

    private var inFlight: [String: Task<UIImage?, Never>] = [:]

    private nonisolated static let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.urlCache = URLCache(
            memoryCapacity: 8 * 1024 * 1024,
            diskCapacity: 120 * 1024 * 1024,
            diskPath: "ArtworkURLCache"
        )
        config.requestCachePolicy = .returnCacheDataElseLoad
        config.httpMaximumConnectionsPerHost = 6
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 30
        return URLSession(configuration: config)
    }()

    private nonisolated static let maxDownloadBytes = 15 * 1024 * 1024

    func cancelPendingLoads() {
        for task in inFlight.values { task.cancel() }
        inFlight.removeAll()
    }

    func cachedImage(for url: URL, maxPixelSize: Int) -> UIImage? {
        memoryCache.object(forKey: Self.cacheKey(url: url, maxPixelSize: maxPixelSize) as NSString)
    }

    func loadImage(from url: URL, maxPixelSize: Int) async -> UIImage? {
        let key = Self.cacheKey(url: url, maxPixelSize: maxPixelSize)
        if let hit = memoryCache.object(forKey: key as NSString) {
            return hit
        }

        if let existing = inFlight[key] {
            return await existing.value
        }

        let targetPixels = max(64, maxPixelSize)
        let task = Task.detached(priority: .utility) { () -> UIImage? in
            await Self.fetchAndDecode(url: url, maxPixelSize: targetPixels)
        }
        inFlight[key] = task

        let image = await task.value
        inFlight.removeValue(forKey: key)

        if let image {
            let cost = max(1, Int(image.size.width * image.scale) * Int(image.size.height * image.scale) * 4)
            memoryCache.setObject(image, forKey: key as NSString, cost: cost)
        }
        return image
    }

    private static func cacheKey(url: URL, maxPixelSize: Int) -> String {
        "\(url.absoluteString)|\(max(64, maxPixelSize))"
    }

    private nonisolated static func fetchAndDecode(url: URL, maxPixelSize: Int) async -> UIImage? {
        if url.isFileURL {
            guard let data = try? Data(contentsOf: url, options: .mappedIfSafe),
                  !data.isEmpty,
                  data.count <= maxDownloadBytes else {
                return nil
            }
            return downsample(data: data, maxPixelSize: maxPixelSize)
        }

        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            return nil
        }

        guard !Task.isCancelled else { return nil }
        let policy: URLRequest.CachePolicy = AppExperienceModesStore.isOffline ? .returnCacheDataDontLoad : .returnCacheDataElseLoad
        var request = URLRequest(url: url, cachePolicy: policy, timeoutInterval: 15)
        request.setValue("image/*", forHTTPHeaderField: "Accept")

        do {
            let (data, response) = try await session.data(for: request)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                return nil
            }
            guard !data.isEmpty, data.count <= maxDownloadBytes else { return nil }
            return downsample(data: data, maxPixelSize: maxPixelSize)
        } catch {
            return nil
        }
    }

    private nonisolated static func downsample(data: Data, maxPixelSize: Int) -> UIImage? {
        let sourceOptions: [CFString: Any] = [
            kCGImageSourceShouldCache: false
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions as CFDictionary) else {
            return UIImage(data: data)
        }
        let thumbOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ]
        if let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary) {
            return UIImage(cgImage: cgImage)
        }
        return UIImage(data: data)
    }
}
