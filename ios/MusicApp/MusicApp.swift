import CoreSpotlight
import MusicCore
import SwiftData
import SwiftUI

@main
struct MusicApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @State private var env = AppEnvironment.shared

    init() {
        // Ensure AppEnvironment & WidgetPlaybackBridge are initialized even during headless background AppIntent wakeups.
        _ = AppEnvironment.shared
    }

    var body: some Scene {
        WindowGroup {
            RootTabView()
                .environment(env)
                .preferredColorScheme(env.appearanceMode.colorScheme)
                .tint(AppTheme.accentInk)
                .task {
                    await env.bootstrapIfNeeded()
                }
                .onOpenURL { url in
                    Task {
                        await env.handleDeepLink(url)
                    }
                }
                .onContinueUserActivity(CSSearchableItemActionType) { activity in
                    Task {
                        await env.handleSpotlightActivity(activity)
                    }
                }
                .onChange(of: scenePhase, initial: true) { _, phase in
                    switch phase {
                    case .active:
                        env.handleScenePhaseChanged(isForegroundActive: true, isBackground: false)
                        env.liveActivityCoordinator.sync(from: env.playerService, force: false)
                    case .inactive:
                        env.handleScenePhaseChanged(isForegroundActive: false, isBackground: false)
                        env.libraryStore.savePlaybackSnapshot(env.playerService.makeSnapshot())
                        env.liveActivityCoordinator.sync(from: env.playerService, force: true)
                    case .background:
                        env.handleScenePhaseChanged(isForegroundActive: false, isBackground: true)
                        env.libraryStore.savePlaybackSnapshot(env.playerService.makeSnapshot())
                        env.liveActivityCoordinator.sync(from: env.playerService, force: true)
                    @unknown default:
                        break
                    }
                }
        }
        .modelContainer(env.modelContainer)
    }
}
