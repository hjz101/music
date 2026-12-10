import MusicCore
import SwiftUI

struct RootTabView: View {
    @Environment(AppEnvironment.self) private var env
    @State private var selectedTab = 0
    @State private var showNowPlaying = false

    var body: some View {
        ZStack(alignment: .bottom) {
            TabView(selection: $selectedTab) {
                LibraryView()
                    .tabItem {
                        Label("曲库", systemImage: "music.note.house")
                    }
                    .tag(0)

                SearchView()
                    .tabItem {
                        Label("搜索", systemImage: "magnifyingglass")
                    }
                    .tag(1)

                SourcesView()
                    .tabItem {
                        Label("源管理", systemImage: "puzzlepiece.extension")
                    }
                    .tag(2)
            }

            if env.playerService.currentTrack != nil {
                MiniPlayerBar {
                    showNowPlaying = true
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 56)
            }
        }
        .sheet(isPresented: $showNowPlaying) {
            NowPlayingView()
                .environment(env)
        }
    }
}
