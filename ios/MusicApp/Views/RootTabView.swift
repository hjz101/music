import MusicCore
import SwiftUI

struct RootTabView: View {
    @Environment(AppEnvironment.self) private var env

    var body: some View {
        @Bindable var bindableEnv = env

        ZStack(alignment: .bottom) {
            LyricsPiPHostView(controller: env.lyricsPiPController)
                .frame(width: 1, height: 1)
                .allowsHitTesting(false)

            TabView(selection: $bindableEnv.selectedTab) {
                LibraryView()
                    .tabItem {
                        Label("曲库", systemImage: "music.note")
                    }
                    .tag(0)

                DiscoverView()
                    .tabItem {
                        Label("发现", systemImage: "sparkles")
                    }
                    .tag(1)

                SearchView()
                    .tabItem {
                        Label("搜索", systemImage: "magnifyingglass")
                    }
                    .tag(2)

                SourcesView()
                    .tabItem {
                        Label("源管理", systemImage: "gearshape")
                    }
                    .tag(3)
            }

            if env.playerService.currentTrack != nil {
                MiniPlayerBar {
                    env.openNowPlaying()
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 64)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.86), value: env.playerService.currentTrack?.id)
        .onAppear {
            env.markRootViewMounted()
        }
        .fullScreenCover(
            item: $bindableEnv.activeCover,
            onDismiss: {
                env.handleCoverDismissed()
            }
        ) { cover in
            switch cover {
            case .nowPlaying:
                NowPlayingView()
                    .environment(env)
                    .preferredColorScheme(env.appearanceMode.colorScheme)
                    .tint(AppTheme.accentInk)
            case .drivingMode:
                DrivingModeView()
                    .environment(env)
                    .preferredColorScheme(.dark)
                    .tint(AppTheme.accentInk)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .musicDeviceDidShake)) { _ in
            env.handleDeviceShake()
        }
    }
}
