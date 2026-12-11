import MusicCore
import SwiftUI

struct RootTabView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    private enum SidebarSection: Int, CaseIterable, Identifiable {
        case library = 0
        case discover = 1
        case search = 2
        case sources = 3

        var id: Int { rawValue }

        var title: String {
            switch self {
            case .library: return "曲库"
            case .discover: return "发现"
            case .search: return "搜索"
            case .sources: return "源管理"
            }
        }

        var icon: String {
            switch self {
            case .library: return "music.note"
            case .discover: return "sparkles"
            case .search: return "magnifyingglass"
            case .sources: return "gearshape"
            }
        }
    }

    var body: some View {
        @Bindable var bindableEnv = env

        ZStack(alignment: .top) {
            if horizontalSizeClass == .regular {
                iPadSplitLayout(selectedTab: $bindableEnv.selectedTab)
            } else {
                compactTabLayout(selectedTab: $bindableEnv.selectedTab)
            }

            if let banner = env.shareImportBanner {
                HStack(spacing: 10) {
                    Image(systemName: "square.and.arrow.down.fill")
                        .foregroundStyle(AppTheme.accentPrimary)
                    Text(banner)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(AppTheme.textPrimary)
                        .lineLimit(2)
                    Spacer(minLength: 4)
                    Button {
                        env.shareImportBanner = nil
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption.bold())
                            .foregroundStyle(AppTheme.textSecondary)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .glassCard(cornerRadius: 16)
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.86), value: env.playerService.currentTrack?.id)
        .animation(.spring(response: 0.3, dampingFraction: 0.85), value: env.shareImportBanner)
        .onAppear {
            env.markRootViewMounted()
            env.lyricsPiPController.ensureAttachedToActiveWindow()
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

    @ViewBuilder
    private func compactTabLayout(selectedTab: Binding<Int>) -> some View {
        ZStack(alignment: .bottom) {
            TabView(selection: selectedTab) {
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
    }

    @ViewBuilder
    private func iPadSplitLayout(selectedTab: Binding<Int>) -> some View {
        NavigationSplitView {
            List(
                SidebarSection.allCases,
                selection: Binding<SidebarSection?>(
                    get: { SidebarSection(rawValue: selectedTab.wrappedValue) ?? .library },
                    set: { newValue in
                        if let section = newValue {
                            selectedTab.wrappedValue = section.rawValue
                        }
                    }
                )
            ) { section in
                Label(section.title, systemImage: section.icon)
                    .font(.body.weight(.medium))
                    .tag(section)
            }
            .navigationTitle("Music")
            .safeAreaInset(edge: .bottom) {
                if let track = env.playerService.currentTrack {
                    Button {
                        env.openNowPlaying()
                    } label: {
                        HStack(spacing: 10) {
                            ArtworkView(url: track.artworkURL, seed: track.title, cornerRadius: 10)
                                .frame(width: 42, height: 42)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(track.title)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(AppTheme.textPrimary)
                                    .lineLimit(1)
                                Text(track.artist)
                                    .font(.caption2)
                                    .foregroundStyle(AppTheme.textSecondary)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 4)
                            Image(systemName: env.playerService.status == .playing ? "waveform" : "play.fill")
                                .font(.caption.bold())
                                .foregroundStyle(AppTheme.accentPrimary)
                        }
                        .padding(10)
                        .glassCard(cornerRadius: 16)
                        .padding(.horizontal, 12)
                        .padding(.bottom, 10)
                    }
                    .buttonStyle(.plain)
                }
            }
        } detail: {
            ZStack(alignment: .bottom) {
                switch SidebarSection(rawValue: selectedTab.wrappedValue) ?? .library {
                case .library:
                    LibraryView()
                case .discover:
                    DiscoverView()
                case .search:
                    SearchView()
                case .sources:
                    SourcesView()
                }

                if env.playerService.currentTrack != nil {
                    MiniPlayerBar {
                        env.openNowPlaying()
                    }
                    .frame(maxWidth: 620)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 16)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
        }
        .navigationSplitViewStyle(.balanced)
    }
}
