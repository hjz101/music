import MusicCore
import SwiftData
import SwiftUI

@main
struct MusicApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @State private var env = AppEnvironment()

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
                .onChange(of: scenePhase) { _, phase in
                    switch phase {
                    case .active:
                        env.handleSceneActiveChanged(true)
                        env.liveActivityCoordinator.sync(from: env.playerService, force: false)
                    case .background, .inactive:
                        env.libraryStore.savePlaybackSnapshot(env.playerService.makeSnapshot())
                        env.liveActivityCoordinator.sync(from: env.playerService, force: true)
                        if phase == .background {
                            env.handleSceneActiveChanged(false)
                        }
                    @unknown default:
                        break
                    }
                }
        }
        .modelContainer(env.modelContainer)
    }
}
