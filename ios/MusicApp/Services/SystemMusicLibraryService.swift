import Foundation
import MediaPlayer
import MusicCore
import Observation
import UIKit

/// Bridges DRM-free local songs from iOS `MPMediaLibrary` into playable `Track` records.
@Observable
@MainActor
final class SystemMusicLibraryService {
    static let shared = SystemMusicLibraryService()

    private struct ScanResult: Sendable {
        let tracks: [Track]
        let skippedProtectedOrCloudCount: Int
        let totalInspectedCount: Int
    }

    private(set) var authorizationStatus: MPMediaLibraryAuthorizationStatus
    private(set) var tracks: [Track] = []
    private(set) var skippedProtectedOrCloudCount: Int = 0
    private(set) var totalInspectedCount: Int = 0
    private(set) var isScanning: Bool = false
    private(set) var lastSyncedAt: Date?
    private(set) var statusMessage: String?

    var isSimulatorEnvironment: Bool {
        #if targetEnvironment(simulator)
        true
        #else
        false
        #endif
    }

    var isAuthorized: Bool {
        authorizationStatus == .authorized
    }

    var needsSystemSettingsRedirect: Bool {
        authorizationStatus == .denied || authorizationStatus == .restricted
    }

    var summaryBannerText: String {
        "已读取 \(tracks.count) 首无 DRM 本地歌曲 · 已跳过 \(skippedProtectedOrCloudCount) 首受保护/云端曲目"
    }

    private let artworkCacheDirectory: URL
    private var scanTask: Task<Void, Never>?

    init() {
        self.authorizationStatus = MPMediaLibrary.authorizationStatus()
        let cachesDir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        self.artworkCacheDirectory = cachesDir.appendingPathComponent("SystemMusicArtwork", isDirectory: true)
    }

    func refreshAuthorizationStatus() {
        authorizationStatus = MPMediaLibrary.authorizationStatus()
        updateStatusMessageForCurrentAuthorization()
    }

    func requestAuthorizationAndScan() async {
        let current = MPMediaLibrary.authorizationStatus()
        authorizationStatus = current

        switch current {
        case .authorized:
            await scanLibrary()
        case .notDetermined:
            let grantedStatus = await requestMediaLibraryAuthorization()
            authorizationStatus = grantedStatus
            if grantedStatus == .authorized {
                await scanLibrary()
            } else {
                tracks = []
                skippedProtectedOrCloudCount = 0
                totalInspectedCount = 0
                updateStatusMessageForCurrentAuthorization()
            }
        case .denied, .restricted:
            tracks = []
            skippedProtectedOrCloudCount = 0
            totalInspectedCount = 0
            updateStatusMessageForCurrentAuthorization()
        @unknown default:
            updateStatusMessageForCurrentAuthorization()
        }
    }

    func scanLibrary() async {
        let currentStatus = MPMediaLibrary.authorizationStatus()
        authorizationStatus = currentStatus

        guard currentStatus == .authorized else {
            tracks = []
            skippedProtectedOrCloudCount = 0
            totalInspectedCount = 0
            updateStatusMessageForCurrentAuthorization()
            return
        }

        if isScanning {
            await scanTask?.value
            return
        }

        isScanning = true
        statusMessage = "正在扫描系统音乐资料库…"
        let cacheDir = artworkCacheDirectory

        let task = Task<Void, Never> { [weak self] in
            let result = await Task.detached(priority: .userInitiated) {
                Self.performLibraryScan(artworkCacheDirectory: cacheDir)
            }.value

            guard let self else { return }
            self.tracks = result.tracks
            self.skippedProtectedOrCloudCount = result.skippedProtectedOrCloudCount
            self.totalInspectedCount = result.totalInspectedCount
            self.lastSyncedAt = Date()
            self.isScanning = false

            if result.tracks.isEmpty && self.isSimulatorEnvironment {
                self.statusMessage = "当前运行在 iOS 模拟器中，模拟器不含系统音乐同步曲库；请在真机上同步无 DRM 本地音乐后扫描。"
            } else if result.tracks.isEmpty && result.skippedProtectedOrCloudCount > 0 {
                self.statusMessage = "系统音乐中的 \(result.skippedProtectedOrCloudCount) 首曲目均为 Apple Music 流媒体受保护或云端曲目，系统限制第三方播放器读取 DRM 音频。"
            } else if result.tracks.isEmpty {
                self.statusMessage = "未在系统「音乐」App 中发现可播放的无 DRM 本地歌曲。"
            } else {
                self.statusMessage = nil
            }
        }
        scanTask = task
        await task.value
    }

    func openSystemSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }

    func resolveMediaSource(for track: Track) -> ResolvedMediaSource? {
        SystemMusicLibraryBridge.resolveMediaSource(for: track)
    }

    private func updateStatusMessageForCurrentAuthorization() {
        switch authorizationStatus {
        case .authorized:
            if tracks.isEmpty && isSimulatorEnvironment {
                statusMessage = "模拟器环境默认没有同步的本地音乐；连接真机即可读取系统「音乐」中的无 DRM 歌曲。"
            } else {
                statusMessage = nil
            }
        case .notDetermined:
            statusMessage = "授权后仅读取本机无 DRM 歌曲，自动跳过受保护的 Apple Music 流媒体与云端曲目。"
        case .denied:
            statusMessage = "尚未授予「媒体与 Apple Music」访问权限，请前往系统设置开启后再同步。"
        case .restricted:
            statusMessage = "当前设备的媒体资料库访问受到系统限制（如屏幕使用时间或设备管理策略）。"
        @unknown default:
            statusMessage = "媒体资料库授权状态未知，请稍后重试。"
        }
    }

    private func requestMediaLibraryAuthorization() async -> MPMediaLibraryAuthorizationStatus {
        await withCheckedContinuation { continuation in
            MPMediaLibrary.requestAuthorization { status in
                continuation.resume(returning: status)
            }
        }
    }

    nonisolated private static func performLibraryScan(artworkCacheDirectory: URL) -> ScanResult {
        let query = MPMediaQuery.songs()
        let items = query.items ?? []
        guard !items.isEmpty else {
            return ScanResult(tracks: [], skippedProtectedOrCloudCount: 0, totalInspectedCount: 0)
        }

        let fm = FileManager.default
        if !fm.fileExists(atPath: artworkCacheDirectory.path) {
            try? fm.createDirectory(at: artworkCacheDirectory, withIntermediateDirectories: true)
        }

        var descriptors: [SystemMusicLibraryBridge.MediaItemDescriptor] = []
        descriptors.reserveCapacity(items.count)

        for item in items {
            let persistentID = item.persistentID
            let isCloud = item.isCloudItem
            let hasProtected = item.hasProtectedAsset
            let assetURLString = item.assetURL?.absoluteString

            var artworkPath: String?
            if !isCloud, !hasProtected, let rawURL = assetURLString, !rawURL.isEmpty {
                artworkPath = cachedArtworkPath(
                    for: item,
                    persistentID: persistentID,
                    cacheDirectory: artworkCacheDirectory,
                    fileManager: fm
                )
            }

            let descriptor = SystemMusicLibraryBridge.MediaItemDescriptor(
                persistentID: persistentID,
                title: item.title ?? "",
                artist: item.artist ?? item.albumArtist ?? "",
                album: item.albumTitle,
                duration: item.playbackDuration,
                assetURLString: assetURLString,
                isCloudItem: isCloud,
                hasProtectedAsset: hasProtected,
                artworkPath: artworkPath
            )
            descriptors.append(descriptor)
        }

        let playable = SystemMusicLibraryBridge.filterPlayableItems(descriptors)
        let skipped = max(0, descriptors.count - playable.count)
        let tracks = playable.map(SystemMusicLibraryBridge.toTrack)
        return ScanResult(
            tracks: tracks,
            skippedProtectedOrCloudCount: skipped,
            totalInspectedCount: descriptors.count
        )
    }

    nonisolated private static func cachedArtworkPath(
        for item: MPMediaItem,
        persistentID: UInt64,
        cacheDirectory: URL,
        fileManager: FileManager
    ) -> String? {
        let targetURL = cacheDirectory.appendingPathComponent("mpmedia-\(persistentID).jpg")
        if fileManager.fileExists(atPath: targetURL.path) {
            return targetURL.path
        }
        guard let artwork = item.artwork,
              let image = artwork.image(at: CGSize(width: 320, height: 320)),
              let data = image.jpegData(compressionQuality: 0.82) else {
            return nil
        }
        do {
            try data.write(to: targetURL, options: [.atomic])
            return targetURL.path
        } catch {
            return nil
        }
    }
}
