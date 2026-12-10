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
                        Label("曲库", systemImage: "music.note.house.fill")
                    }
                    .tag(0)

                SearchView()
                    .tabItem {
                        Label("搜索", systemImage: "magnifyingglass")
                    }
                    .tag(1)

                SourcesView()
                    .tabItem {
                        Label("源管理", systemImage: "sparkles.rectangle.stack.fill")
                    }
                    .tag(2)
            }

            if env.playerService.currentTrack != nil {
                MiniPlayerBar {
                    showNowPlaying = true
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 64)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.86), value: env.playerService.currentTrack?.id)
        .fullScreenCover(isPresented: $showNowPlaying) {
            NowPlayingView()
                .environment(env)
                .preferredColorScheme(.dark)
                .tint(AppTheme.accentPrimary)
        }
    }
}
