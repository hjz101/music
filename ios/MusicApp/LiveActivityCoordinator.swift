import Foundation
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

    private var lastWidgetFingerprint: String?
    private var lastActivityFingerprint: String?
    private var lastActivityProgressUpdateAt: Date = .distantPast
    private var syncTask: Task<Void, Never>?
    private var activeActivityId: String?

    private var cachedArtworkTrackKey: String?
    private var cachedArtworkFileName: String?
    private var artworkFetchTask: Task<Void, Never>?

    func sync(from player: AudioPlayerService, force: Bool = false) {
        guard let track = player.currentTrack else {
            artworkFetchTask?.cancel()
            artworkFetchTask = nil
            cachedArtworkTrackKey = nil
            cachedArtworkFileName = nil
            if lastWidgetFingerprint != "empty" || force {
                lastWidgetFingerprint = "empty"
                SharedWidgetStore.clear()
                WidgetCenter.shared.reloadTimelines(ofKind: Self.widgetKind)
            }
            endLiveActivityIfNeeded()
            return
        }

        let trackKey = "\(track.sourceId)::\(track.id)"
        if cachedArtworkTrackKey != trackKey {
            cachedArtworkTrackKey = trackKey
            cachedArtworkFileName = nil
            fetchArtworkThumbnail(for: track, trackKey: trackKey, player: player)
        }

        let isPlaying = player.status == .playing
        let quality = player.activeQuality ?? player.preferredQuality
        let qualityLabel = Self.qualityBadgeText(quality)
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

        let widgetFingerprint = "\(trackKey)|\(snapshot.isPlaying)|\(snapshot.qualityLabel)|\(artworkName ?? "")"
        if widgetFingerprint != lastWidgetFingerprint || force {
            lastWidgetFingerprint = widgetFingerprint
            WidgetCenter.shared.reloadTimelines(ofKind: Self.widgetKind)
        }

        updateLiveActivity(snapshot: snapshot, structuralFingerprint: widgetFingerprint, force: force)
    }

    private func fetchArtworkThumbnail(for track: Track, trackKey: String, player: AudioPlayerService) {
        artworkFetchTask?.cancel()
        artworkFetchTask = nil
        guard SharedWidgetStore.isAppGroupAvailable, let url = track.artworkURL else {
            return
        }

        artworkFetchTask = Task { [weak self, weak player] in
            guard let jpegData = await Self.loadDownscaledJPEG(from: url), !Task.isCancelled else {
                return
            }
            let savedFileName = SharedWidgetStore.saveArtworkData(jpegData, forTrackKey: trackKey)
            await MainActor.run { [weak self, weak player] in
                guard let self, let player, self.cachedArtworkTrackKey == trackKey, let savedFileName else {
                    return
                }
                self.cachedArtworkFileName = savedFileName
                self.sync(from: player, force: true)
            }
        }
    }

    private nonisolated static func loadDownscaledJPEG(from url: URL) async -> Data? {
        let image: UIImage?
        if url.isFileURL {
            guard isAllowedLocalCoverURL(url) else { return nil }
            image = UIImage(contentsOfFile: url.path)
        } else {
            guard let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http" else {
                return nil
            }
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = 8
            config.timeoutIntervalForResource = 12
            let session = URLSession(configuration: config)
            defer { session.finishTasksAndInvalidate() }
            do {
                let (data, response) = try await session.data(from: url)
                guard !Task.isCancelled else { return nil }
                if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                    return nil
                }
                guard data.count <= 5 * 1024 * 1024 else { return nil }
                image = UIImage(data: data)
            } catch {
                return nil
            }
        }

        guard let image else { return nil }
        let targetSide: CGFloat = 160
        let rendererFormat = UIGraphicsImageRendererFormat()
        rendererFormat.scale = 1.0
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: targetSide, height: targetSide), format: rendererFormat)
        let scaled = renderer.image { _ in
            let aspect = image.size.width / max(1, image.size.height)
            let drawRect: CGRect
            if aspect >= 1 {
                let width = targetSide * aspect
                drawRect = CGRect(x: -(width - targetSide) / 2, y: 0, width: width, height: targetSide)
            } else {
                let height = targetSide / max(0.01, aspect)
                drawRect = CGRect(x: 0, y: -(height - targetSide) / 2, width: targetSide, height: height)
            }
            image.draw(in: drawRect)
        }
        return scaled.jpegData(compressionQuality: 0.78)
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
        structuralFingerprint: String,
        force: Bool
    ) {
        #if canImport(ActivityKit) && os(iOS)
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            return
        }

        let liveActivities = Activity<MusicPlaybackActivityAttributes>.activities.filter {
            $0.activityState == .active || $0.activityState == .stale
        }
        let liveIds = liveActivities.map(\.id)
        let primaryId: String?
        if let activeId = activeActivityId, liveIds.contains(activeId) {
            primaryId = activeId
        } else {
            primaryId = liveIds.first
            activeActivityId = primaryId
        }
        let duplicateIds = liveIds.filter { $0 != primaryId }

        let now = Date()
        let isStructuralChange = structuralFingerprint != lastActivityFingerprint
        if primaryId != nil,
           !force,
           !isStructuralChange,
           now.timeIntervalSince(lastActivityProgressUpdateAt) < 15.0 {
            return
        }

        let state = MusicPlaybackActivityAttributes.ContentState(
            title: snapshot.title,
            artist: snapshot.artist,
            isPlaying: snapshot.isPlaying,
            qualityLabel: snapshot.qualityLabel,
            progress: snapshot.progress,
            artworkFileName: snapshot.artworkFileName
        )
        let content = ActivityContent(state: state, staleDate: nil)

        if let primaryId {
            lastActivityFingerprint = structuralFingerprint
            lastActivityProgressUpdateAt = now
            enqueueActivityOperation {
                await Self.performActivityUpdate(id: primaryId, content: content, endExtraIds: duplicateIds)
            }
        } else if snapshot.isPlaying {
            let attributes = MusicPlaybackActivityAttributes(sourceLabel: "Music")
            do {
                let activity = try Activity.request(
                    attributes: attributes,
                    content: content,
                    pushType: nil
                )
                activeActivityId = activity.id
                lastActivityFingerprint = structuralFingerprint
                lastActivityProgressUpdateAt = now
            } catch {
                // Gracefully ignore when Live Activities are unavailable (e.g., background start or free signing);
                // do not commit lastActivityFingerprint so foreground retry succeeds.
            }
        }
        #endif
    }

    private func endLiveActivityIfNeeded() {
        #if canImport(ActivityKit) && os(iOS)
        lastActivityFingerprint = nil
        activeActivityId = nil
        guard !Activity<MusicPlaybackActivityAttributes>.activities.isEmpty else { return }
        enqueueActivityOperation {
            await Self.performEndAllActivities()
        }
        #endif
    }

    #if canImport(ActivityKit) && os(iOS)
    private nonisolated static func performActivityUpdate(
        id: String,
        content: ActivityContent<MusicPlaybackActivityAttributes.ContentState>,
        endExtraIds: [String]
    ) async {
        let extraSet = Set(endExtraIds)
        for activity in Activity<MusicPlaybackActivityAttributes>.activities {
            if activity.id == id {
                await activity.update(content)
            } else if extraSet.contains(activity.id) {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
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
