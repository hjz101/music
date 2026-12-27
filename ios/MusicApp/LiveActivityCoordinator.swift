import Foundation
import ImageIO
import MusicCore
import MusicWidgetShared
import UIKit
import WidgetKit

#if canImport(ActivityKit) && os(iOS)
import ActivityKit
#endif

@MainActor
final class LiveActivityCoordinator {
    static let widgetKind = "MusicNowPlayingWidget"
    static let playPauseControlKind = "MusicPlayPauseControl"

    private var lastWidgetFingerprint: String?
    private var lastActivityFingerprint: String?
    private var lastActivityLyricLine: String?
    private var lastActivityProgressUpdateAt: Date = .distantPast
    private var syncTask: Task<Void, Never>?
    private var activeActivityId: String?

    private var cachedArtworkTrackKey: String?
    private var cachedArtworkFileName: String?
    private var inFlightArtworkTrackKey: String?
    private var lastArtworkAttemptAt: Date = .distantPast
    private var artworkFetchTask: Task<Void, Never>?

    func sync(from player: AudioPlayerService, force: Bool = false) {
        guard let track = player.currentTrack else {
            artworkFetchTask?.cancel()
            artworkFetchTask = nil
            inFlightArtworkTrackKey = nil
            cachedArtworkTrackKey = nil
            cachedArtworkFileName = nil
            if lastWidgetFingerprint != "empty" || force {
                lastWidgetFingerprint = "empty"
                SharedWidgetStore.clear()
                WidgetCenter.shared.reloadTimelines(ofKind: Self.widgetKind)
                ControlCenter.shared.reloadControls(ofKind: Self.playPauseControlKind)
            }
            endLiveActivityIfNeeded()
            return
        }

        let trackKey = "\(track.sourceId)::\(track.id)"
        let artworkCacheKey = "\(trackKey)::\(track.artworkURL?.absoluteString ?? "")"
        if cachedArtworkTrackKey != artworkCacheKey {
            cachedArtworkTrackKey = artworkCacheKey
            cachedArtworkFileName = nil
            fetchArtworkThumbnail(for: track, trackKey: artworkCacheKey, player: player)
        } else if cachedArtworkFileName == nil,
                  inFlightArtworkTrackKey != artworkCacheKey,
                  track.artworkURL != nil,
                  Date().timeIntervalSince(lastArtworkAttemptAt) >= 15.0 {
            // Retry transient network failure for the active track after cooldown.
            fetchArtworkThumbnail(for: track, trackKey: artworkCacheKey, player: player)
        }

        let isPlaying = player.status == .playing
        let quality = player.activeQuality ?? player.preferredQuality
        let qualityLabel = player.localFileFormat(for: track) ?? Self.qualityBadgeText(quality)
        let artworkName = cachedArtworkFileName
        let snapshot = SharedNowPlayingSnapshot(
            trackId: trackKey,
            title: track.title,
            artist: track.artist,
            album: track.album,
            isPlaying: isPlaying,
            qualityLabel: qualityLabel,
            currentTime: player.currentTime,
            duration: player.duration,
            artworkFileName: artworkName
        )

        SharedWidgetStore.save(snapshot)

        let currentLyricLine: String? = {
            guard let doc = player.lyrics, doc.isSynced,
                  let idx = doc.activeLineIndex(at: player.currentTime) else { return nil }
            let text = doc.lines[idx].text.trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : text
        }()

        let widgetFingerprint = "\(trackKey)|\(snapshot.isPlaying)|\(snapshot.qualityLabel)|\(artworkName ?? "")"
        if widgetFingerprint != lastWidgetFingerprint || force {
            lastWidgetFingerprint = widgetFingerprint
            WidgetCenter.shared.reloadTimelines(ofKind: Self.widgetKind)
            ControlCenter.shared.reloadControls(ofKind: Self.playPauseControlKind)
        }

        updateLiveActivity(
            snapshot: snapshot,
            currentLyricLine: currentLyricLine,
            structuralFingerprint: widgetFingerprint,
            force: force
        )
    }

    func cancelPendingArtwork() {
        artworkFetchTask?.cancel()
        inFlightArtworkTrackKey = nil
    }

    private func fetchArtworkThumbnail(for track: Track, trackKey: String, player: AudioPlayerService) {
        artworkFetchTask?.cancel()
        artworkFetchTask = nil
        inFlightArtworkTrackKey = nil
        guard SharedWidgetStore.isAppGroupAvailable, let url = track.artworkURL else {
            return
        }

        inFlightArtworkTrackKey = trackKey
        lastArtworkAttemptAt = Date()
        artworkFetchTask = Task.detached(priority: .utility) { [weak self, weak player] in
            guard let jpegData = await Self.loadDownscaledJPEG(from: url), !Task.isCancelled else {
                await MainActor.run { [weak self] in
                    if self?.inFlightArtworkTrackKey == trackKey {
                        self?.inFlightArtworkTrackKey = nil
                    }
                }
                return
            }
            guard !Task.isCancelled else { return }
            let savedFileName = SharedWidgetStore.saveArtworkData(jpegData, forTrackKey: trackKey)
            await MainActor.run { [weak self, weak player] in
                guard let self else { return }
                if self.inFlightArtworkTrackKey == trackKey {
                    self.inFlightArtworkTrackKey = nil
                }
                guard let player, self.cachedArtworkTrackKey == trackKey, let savedFileName else {
                    return
                }
                self.cachedArtworkFileName = savedFileName
                self.sync(from: player, force: true)
            }
        }
    }

    private nonisolated static func loadDownscaledJPEG(from url: URL) async -> Data? {
        let rawData: Data
        if url.isFileURL {
            guard isAllowedLocalCoverURL(url),
                  let fileSize = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize,
                  fileSize <= 5 * 1024 * 1024,
                  let data = try? Data(contentsOf: url),
                  data.count <= 5 * 1024 * 1024 else {
                return nil
            }
            rawData = data
        } else {
            guard !AppExperienceModesStore.isOffline, let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http" else {
                return nil
            }
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = 8
            config.timeoutIntervalForResource = 12
            let session = URLSession(configuration: config)
            defer { session.finishTasksAndInvalidate() }
            do {
                let (bytes, response) = try await session.bytes(from: url)
                guard !Task.isCancelled else { return nil }
                if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                    return nil
                }
                let maxBytes = 5 * 1024 * 1024
                var collected = Data()
                collected.reserveCapacity(min(256 * 1024, max(0, Int(response.expectedContentLength))))
                for try await byte in bytes {
                    guard !Task.isCancelled else { return nil }
                    collected.append(byte)
                    if collected.count > maxBytes {
                        return nil
                    }
                }
                rawData = collected
            } catch {
                return nil
            }
        }

        // Decode directly to a <=160px thumbnail via ImageIO without inflating full-res bitmaps into RAM.
        guard let source = CGImageSourceCreateWithData(rawData as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: false,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 160
        ]
        guard let cgThumb = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        return UIImage(cgImage: cgThumb).jpegData(compressionQuality: 0.78)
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

    private func enqueueActivityOperation(_ operation: @escaping @Sendable () async -> Void) {
        let previous = syncTask
        syncTask = Task {
            await previous?.value
            await operation()
        }
    }

    private func updateLiveActivity(
        snapshot: SharedNowPlayingSnapshot,
        currentLyricLine: String?,
        structuralFingerprint: String,
        force: Bool
    ) {
        #if canImport(ActivityKit) && os(iOS)
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            return
        }

        let now = Date()
        let isStructuralChange = structuralFingerprint != lastActivityFingerprint
        let isLyricChange = currentLyricLine != lastActivityLyricLine && currentLyricLine != nil
        let minInterval: TimeInterval = isLyricChange ? 2.5 : 15.0
        if activeActivityId != nil,
           !force,
           !isStructuralChange,
           now.timeIntervalSince(lastActivityProgressUpdateAt) < minInterval {
            return
        }

        let state = MusicPlaybackActivityAttributes.ContentState(
            title: snapshot.title,
            artist: snapshot.artist,
            isPlaying: snapshot.isPlaying,
            qualityLabel: snapshot.qualityLabel,
            progress: snapshot.progress,
            artworkFileName: snapshot.artworkFileName,
            currentLyricLine: currentLyricLine
        )
        let content = ActivityContent(state: state, staleDate: nil)
        let preferredId = activeActivityId
        let shouldRequestIfMissing = snapshot.isPlaying

        enqueueActivityOperation { [weak self] in
            let outcomeId = await Self.performSerializedSync(
                preferredId: preferredId,
                content: content,
                shouldRequestIfMissing: shouldRequestIfMissing
            )
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.activeActivityId = outcomeId
                if outcomeId != nil {
                    self.lastActivityFingerprint = structuralFingerprint
                    self.lastActivityLyricLine = currentLyricLine
                    self.lastActivityProgressUpdateAt = now
                }
            }
        }
        #endif
    }

    private func endLiveActivityIfNeeded() {
        #if canImport(ActivityKit) && os(iOS)
        lastActivityFingerprint = nil
        activeActivityId = nil
        enqueueActivityOperation {
            await Self.performEndAllActivities()
        }
        #endif
    }

    #if canImport(ActivityKit) && os(iOS)
    private nonisolated static func performSerializedSync(
        preferredId: String?,
        content: ActivityContent<MusicPlaybackActivityAttributes.ContentState>,
        shouldRequestIfMissing: Bool
    ) async -> String? {
        let liveActivities = Activity<MusicPlaybackActivityAttributes>.activities.filter {
            $0.activityState == .active || $0.activityState == .stale
        }
        let primary = liveActivities.first(where: { $0.id == preferredId }) ?? liveActivities.first

        if let primary {
            await primary.update(content)
            for extra in liveActivities where extra.id != primary.id {
                await extra.end(nil, dismissalPolicy: .immediate)
            }
            return primary.id
        }

        guard shouldRequestIfMissing else { return nil }
        let attributes = MusicPlaybackActivityAttributes(sourceLabel: "Music")
        do {
            let created = try Activity.request(
                attributes: attributes,
                content: content,
                pushType: nil
            )
            return created.id
        } catch {
            return nil
        }
    }

    private nonisolated static func performEndAllActivities() async {
        for activity in Activity<MusicPlaybackActivityAttributes>.activities {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
    }
    #endif

    private static func qualityBadgeText(_ quality: AudioQuality) -> String {
        switch quality {
        case .flac, .flac24bit: return "LOSSLESS"
        case .hires: return "HI-RES"
        case .atmos, .atmosPlus: return "ATMOS"
        case .master: return "MASTER"
        default: return quality.rawValue.uppercased()
        }
    }
}
