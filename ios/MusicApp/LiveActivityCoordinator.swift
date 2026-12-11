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

    func sync(from player: AudioPlayerService, force: Bool = false) {
        guard let track = player.currentTrack else {
            if lastWidgetFingerprint != "empty" || force {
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
        if widgetFingerprint != lastWidgetFingerprint || force {
            lastWidgetFingerprint = widgetFingerprint
            WidgetCenter.shared.reloadTimelines(ofKind: Self.widgetKind)
        }

        updateLiveActivity(snapshot: snapshot, structuralFingerprint: widgetFingerprint, force: force)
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
            progress: snapshot.progress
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
