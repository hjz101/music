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
                .task {
                    await env.bootstrapIfNeeded()
                }
                .onChange(of: scenePhase) { _, phase in
                    if phase != .active {
                        env.libraryStore.savePlaybackSnapshot(env.playerService.makeSnapshot())
                    }
                }
        }
        .modelContainer(env.modelContainer)
    }
}
