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
                .onChange(of: scenePhase) { _, phase in
                    switch phase {
                    case .active:
                        env.downloadManager.resumeAll()
                    case .background, .inactive:
                        env.libraryStore.savePlaybackSnapshot(env.playerService.makeSnapshot())
                        if phase == .background {
                            env.downloadManager.pauseAll()
                        }
                    @unknown default:
                        break
                    }
                }
        }
        .modelContainer(env.modelContainer)
    }
}
