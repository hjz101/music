import MusicCore
import SwiftUI

struct RootTabView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var showGlobalCommandPalette = false
    @State private var showCommandSettingsSheet = false

    var body: some View {
        @Bindable var bindableEnv = env

        ZStack(alignment: .bottom) {
            TabView(selection: $bindableEnv.selectedTab) {
                Tab("发现", systemImage: "safari.fill", value: 0) {
                    DiscoverHomeFeedView()
                }

                Tab("广场", systemImage: "sparkles", value: 1) {
                    DiscoverView()
                }

                Tab("音源", systemImage: "music.note.tv.fill", value: 2) {
                    SourcesHubView()
                }

                Tab("我的", systemImage: "person.fill", value: 3) {
                    LibraryView()
                }
            }
            .tabViewStyle(.sidebarAdaptable)
            .libraryWriteFeedback(env.libraryStore)

            if env.playerService.currentTrack != nil {
                MiniPlayerBar {
                    env.openNowPlaying()
                }
                .frame(maxWidth: horizontalSizeClass == .regular ? 620 : .infinity)
                .padding(.horizontal, horizontalSizeClass == .regular ? 24 : 16)
                .padding(.bottom, horizontalSizeClass == .regular ? 18 : 64)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .safeAreaInset(edge: .top) {
            if env.musicAlarmStore.activeRingingAlarmId != nil {
                Button("停止音乐闹钟", systemImage: "alarm.fill") { env.stopMusicAlarm() }
                    .buttonStyle(.borderedProminent)
            }
            if let banner = env.shareImportBanner {
                HStack(spacing: 10) {
                    Image(systemName: "square.and.arrow.down.fill")
                        .foregroundStyle(AppTheme.accentPrimary)
                    Text(banner)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(AppTheme.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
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
                .padding(.top, 4)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.86), value: env.playerService.currentTrack?.id)
        .animation(.spring(response: 0.3, dampingFraction: 0.85), value: env.shareImportBanner)
        .onAppear {
            env.markRootViewMounted()
            env.lyricsPiPController.ensureAttachedToActiveWindow()
        }
        .sheet(isPresented: $bindableEnv.showSearchSheet) {
            SearchView(showsDismissButton: true)
                .environment(env)
                .preferredColorScheme(env.appearanceMode.colorScheme)
                .tint(AppTheme.accentInk)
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
            case .bedsideClock:
                BedsideVinylClockView()
                    .environment(env)
                    .preferredColorScheme(.dark)
                    .tint(AppTheme.accentInk)
            }
        }
        .sheet(isPresented: $bindableEnv.showSongRecognitionSheet) {
            SongRecognitionSheet()
                .environment(env)
                .preferredColorScheme(env.appearanceMode.colorScheme)
                .tint(AppTheme.accentInk)
        }
        .onChange(of: env.sleepEnhancementController.controlLabel(for: env.playerService)) { _, _ in
            ControlCenterActionBridge.syncState(from: env)
        }
        .onReceive(NotificationCenter.default.publisher(for: .musicDeviceDidShake)) { _ in
            env.handleDeviceShake()
        }
        .onReceive(NotificationCenter.default.publisher(for: .xinranOpenQuickCommandPalette)) { _ in
            showGlobalCommandPalette = true
        }
        .externalMusicKeyboardShortcuts(env: env)
        .sheet(isPresented: $showGlobalCommandPalette) {
            QuickCommandPaletteSheet(store: .shared) { commandID in
                switch commandID {
                case .toggleOfflineMode:
                    AppExperienceModesStore.shared.pureOfflineModeEnabled.toggle()
                case .bedsideClock:
                    env.openBedsideClock()
                default:
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
                        showCommandSettingsSheet = true
                    }
                }
            }
            .environment(env)
            .preferredColorScheme(env.appearanceMode.colorScheme)
            .tint(AppTheme.accentInk)
        }
        .sheet(isPresented: $showCommandSettingsSheet) {
            SourcesView(showsDismissButton: true)
                .environment(env)
                .preferredColorScheme(env.appearanceMode.colorScheme)
                .tint(AppTheme.accentInk)
        }
    }
}
