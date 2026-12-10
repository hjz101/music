import MusicCore
import SwiftData
import SwiftUI

@main
struct MusicApp: App {
    @State private var env = AppEnvironment()

    var body: some Scene {
        WindowGroup {
            RootTabView()
                .environment(env)
                .task {
                    await env.bootstrapIfNeeded()
                }
        }
        .modelContainer(env.modelContainer)
    }
}
