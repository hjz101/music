import Foundation
import MusicCore
import MusicWidgetShared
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

    func sync(from player: AudioPlayerService) {
        guard let track = player.currentTrack else {
            if lastWidgetFingerprint != "empty" {
                lastWidgetFingerprint = "empty"
                SharedWidgetStore.clear()
                WidgetCenter.shared.reloadTimelines(ofKind: Self.widgetKind)
            }
            endLiveActivityIfNeeded()
            return
        }

        let isPlaying = player.status == .playing
        let quality = player.activeQuality ?? player.preferredQuality
        let qualityLabel = Self.qualityBadgeText(quality)
        let snapshot = SharedNowPlayingSnapshot(
            trackId: "\(track.sourceId)::\(track.id)",
            title: track.title,
            artist: track.artist,
            album: track.album,
            isPlaying: isPlaying,
            qualityLabel: qualityLabel,
            currentTime: player.currentTime,
            duration: player.duration
        )

        SharedWidgetStore.save(snapshot)

        let widgetFingerprint = "\(snapshot.trackId ?? "")|\(snapshot.isPlaying)|\(snapshot.qualityLabel)"
        if widgetFingerprint != lastWidgetFingerprint {
            lastWidgetFingerprint = widgetFingerprint
            WidgetCenter.shared.reloadTimelines(ofKind: Self.widgetKind)
        }

        updateLiveActivity(snapshot: snapshot, structuralFingerprint: widgetFingerprint)
    }

    private func updateLiveActivity(snapshot: SharedNowPlayingSnapshot, structuralFingerprint: String) {
        #if canImport(ActivityKit) && os(iOS)
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            return
        }

        let now = Date()
        let isStructuralChange = structuralFingerprint != lastActivityFingerprint
        if !isStructuralChange && now.timeIntervalSince(lastActivityProgressUpdateAt) < 15.0 {
            return
        }
        lastActivityFingerprint = structuralFingerprint
        lastActivityProgressUpdateAt = now

        let state = MusicPlaybackActivityAttributes.ContentState(
            title: snapshot.title,
            artist: snapshot.artist,
            isPlaying: snapshot.isPlaying,
            qualityLabel: snapshot.qualityLabel,
            progress: snapshot.progress
        )
        let content = ActivityContent(state: state, staleDate: nil)

        let existingId = activeActivityId ?? Activity<MusicPlaybackActivityAttributes>.activities.first?.id
        if let existingId {
            activeActivityId = existingId
            syncTask?.cancel()
            syncTask = Task {
                await Self.performActivityUpdate(id: existingId, content: content)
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
            } catch {
                // Gracefully ignore when Live Activities are unavailable or restricted under free signing.
            }
        }
        #endif
    }

    private func endLiveActivityIfNeeded() {
        #if canImport(ActivityKit) && os(iOS)
        lastActivityFingerprint = nil
        let targetId = activeActivityId ?? Activity<MusicPlaybackActivityAttributes>.activities.first?.id
        activeActivityId = nil
        guard let targetId else { return }
        syncTask?.cancel()
        syncTask = Task {
            await Self.performActivityEnd(id: targetId)
        }
        #endif
    }

    #if canImport(ActivityKit) && os(iOS)
    private nonisolated static func performActivityUpdate(
        id: String,
        content: ActivityContent<MusicPlaybackActivityAttributes.ContentState>
    ) async {
        for activity in Activity<MusicPlaybackActivityAttributes>.activities where activity.id == id {
            await activity.update(content)
        }
    }

    private nonisolated static func performActivityEnd(id: String) async {
        for activity in Activity<MusicPlaybackActivityAttributes>.activities where activity.id == id {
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
