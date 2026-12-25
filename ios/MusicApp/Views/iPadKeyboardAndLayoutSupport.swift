import MusicCore
import SwiftUI

extension Notification.Name {
    static let xinranOpenQuickCommandPalette = Notification.Name("com.hjz101.music.openQuickCommandPalette")
}

/// Metadata entry describing an external keyboard shortcut for help / cheat-sheet UI.
struct KeyboardShortcutDescriptor: Identifiable, Hashable, Sendable {
    let id: String
    let keyDisplay: String
    let title: String
    let detail: String
    let category: String
    let systemImage: String

    static let allShortcuts: [KeyboardShortcutDescriptor] = [
        KeyboardShortcutDescriptor(
            id: "play_pause_cmd_p",
            keyDisplay: "⌘ P",
            title: "播放 / 暂停",
            detail: "全局切换当前曲目播放状态（不影响搜索输入）",
            category: "播放控制",
            systemImage: "playpause.fill"
        ),
        KeyboardShortcutDescriptor(
            id: "play_pause_ctrl_space",
            keyDisplay: "⌃ Space",
            title: "播放 / 暂停（备选）",
            detail: "使用 Control + 空格安全切换播放/暂停",
            category: "播放控制",
            systemImage: "playpause"
        ),
        KeyboardShortcutDescriptor(
            id: "play_pause_now_playing_space",
            keyDisplay: "Space",
            title: "播放页快捷播放 / 暂停",
            detail: "仅在全屏播放页生效，避免干扰文本框输入空格",
            category: "播放控制",
            systemImage: "space"
        ),
        KeyboardShortcutDescriptor(
            id: "pause_cmd_dot",
            keyDisplay: "⌘ .",
            title: "暂停播放",
            detail: "立即暂停当前播放",
            category: "播放控制",
            systemImage: "pause.fill"
        ),
        KeyboardShortcutDescriptor(
            id: "next_track",
            keyDisplay: "⌘ →",
            title: "下一首",
            detail: "切换到队列中的下一首曲目",
            category: "播放控制",
            systemImage: "forward.end.fill"
        ),
        KeyboardShortcutDescriptor(
            id: "prev_track",
            keyDisplay: "⌘ ←",
            title: "上一首",
            detail: "返回上一首或回到当前曲目开头",
            category: "播放控制",
            systemImage: "backward.end.fill"
        ),
        KeyboardShortcutDescriptor(
            id: "toggle_favorite",
            keyDisplay: "⌘ L",
            title: "喜欢 / 取消喜欢",
            detail: "收藏或取消收藏当前正在播放的歌曲",
            category: "曲库与导航",
            systemImage: "heart.fill"
        ),
        KeyboardShortcutDescriptor(
            id: "open_search",
            keyDisplay: "⌘ F",
            title: "打开搜索",
            detail: "快速唤起全库与全音源搜索面板",
            category: "曲库与导航",
            systemImage: "magnifyingglass"
        ),
        KeyboardShortcutDescriptor(
            id: "open_command_palette",
            keyDisplay: "⌘ K",
            title: "快捷指令面板",
            detail: "搜索并直达均衡器、歌词、离线与系统设置",
            category: "曲库与导航",
            systemImage: "command"
        ),
        KeyboardShortcutDescriptor(
            id: "open_now_playing",
            keyDisplay: "⌘ ⇧ P",
            title: "打开正在播放页",
            detail: "展开全屏播放页（iPad 横屏自动双栏显示）",
            category: "曲库与导航",
            systemImage: "music.note"
        )
    ]
}

/// Attaches Magic Keyboard / Bluetooth hardware keyboard shortcuts via hidden SwiftUI buttons
/// inside an `.accessibilityHidden(true)` background layer so text input fields keep full focus.
struct ExternalKeyboardShortcutsModifier: ViewModifier {
    let env: AppEnvironment
    var allowBareSpaceToggle: Bool = false

    func body(content: Content) -> some View {
        content
            .background {
                ZStack {
                    // ⌘ + P: Play / Pause
                    Button("播放/暂停") {
                        env.playerService.togglePlayPause()
                    }
                    .keyboardShortcut("p", modifiers: [.command])

                    // ⌘ + . : Pause
                    Button("暂停") {
                        env.playerService.pause()
                    }
                    .keyboardShortcut(".", modifiers: [.command])

                    // ⌃ + Space: Play / Pause (text-input safe everywhere)
                    Button("控制空格播放/暂停") {
                        env.playerService.togglePlayPause()
                    }
                    .keyboardShortcut(.space, modifiers: [.control])

                    // Bare Space: ONLY enabled on NowPlayingView where no text field is active
                    if allowBareSpaceToggle {
                        Button("空格播放/暂停") {
                            env.playerService.togglePlayPause()
                        }
                        .keyboardShortcut(.space, modifiers: [])
                    }

                    // ⌘ + RightArrow: Next track
                    Button("下一首") {
                        env.playerService.next()
                    }
                    .keyboardShortcut(.rightArrow, modifiers: [.command])

                    // ⌘ + LeftArrow: Previous track
                    Button("上一首") {
                        env.playerService.previous()
                    }
                    .keyboardShortcut(.leftArrow, modifiers: [.command])

                    // ⌘ + K: Quick Command Palette
                    Button("快捷指令面板") {
                        NotificationCenter.default.post(name: .xinranOpenQuickCommandPalette, object: nil)
                    }
                    .keyboardShortcut("k", modifiers: [.command])

                    // ⌘ + F: Search
                    Button("搜索") {
                        env.openSearchTab()
                    }
                    .keyboardShortcut("f", modifiers: [.command])

                    // ⌘ + L: Toggle Favorite on current track
                    Button("喜欢当前歌曲") {
                        if let track = env.playerService.currentTrack {
                            env.toggleFavorite(track)
                        }
                    }
                    .keyboardShortcut("l", modifiers: [.command])

                    // ⌘ + Shift + P: Open Now Playing
                    Button("打开播放页") {
                        env.openNowPlaying()
                    }
                    .keyboardShortcut("p", modifiers: [.command, .shift])
                }
                .frame(width: 0, height: 0)
                .opacity(0)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
    }
}

extension View {
    /// Installs hardware keyboard shortcuts for iPadOS Magic Keyboard / external keyboards.
    /// Pass `allowBareSpaceToggle: true` ONLY on views without focused text input (such as `NowPlayingView`).
    func externalMusicKeyboardShortcuts(
        env: AppEnvironment,
        allowBareSpaceToggle: Bool = false
    ) -> some View {
        modifier(ExternalKeyboardShortcutsModifier(env: env, allowBareSpaceToggle: allowBareSpaceToggle))
    }
}

/// Liquid Glass cheat-sheet displaying all supported external keyboard shortcuts.
struct KeyboardShortcutCheatSheet: View {
    var descriptors: [KeyboardShortcutDescriptor] = KeyboardShortcutDescriptor.allShortcuts

    private var grouped: [(category: String, items: [KeyboardShortcutDescriptor])] {
        let categories = ["播放控制", "曲库与导航"]
        let dict = Dictionary(grouping: descriptors, by: \.category)
        var result: [(String, [KeyboardShortcutDescriptor])] = []
        for cat in categories {
            if let items = dict[cat], !items.isEmpty {
                result.append((cat, items))
            }
        }
        for (cat, items) in dict where !categories.contains(cat) && !items.isEmpty {
            result.append((cat, items))
        }
        return result
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Image(systemName: "keyboard.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.accentPrimary)
                Text("外接键盘快捷键")
                    .font(.headline.weight(.bold))
                    .foregroundStyle(AppTheme.textPrimary)
                Spacer()
                GlassBadge(text: "iPadOS", tint: AppTheme.accentSecondary)
            }

            ForEach(grouped, id: \.category) { section in
                VStack(alignment: .leading, spacing: 6) {
                    Text(section.category)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppTheme.textSecondary)
                        .padding(.horizontal, 4)

                    VStack(spacing: 0) {
                        ForEach(Array(section.items.enumerated()), id: \.element.id) { index, item in
                            HStack(spacing: 12) {
                                Image(systemName: item.systemImage)
                                    .font(.footnote.weight(.semibold))
                                    .foregroundStyle(AppTheme.accentPrimary)
                                    .frame(width: 22)

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.title)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(AppTheme.textPrimary)
                                    Text(item.detail)
                                        .font(.caption2)
                                        .foregroundStyle(AppTheme.textSecondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }

                                Spacer(minLength: 8)

                                Text(item.keyDisplay)
                                    .font(.caption.monospaced().weight(.bold))
                                    .foregroundStyle(AppTheme.textPrimary)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 5)
                                    .background(AppTheme.surfacePill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .strokeBorder(AppTheme.borderHairline, lineWidth: 0.8)
                                    )
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)

                            if index < section.items.count - 1 {
                                Divider()
                                    .opacity(0.25)
                                    .padding(.leading, 46)
                            }
                        }
                    }
                    .glassCard(cornerRadius: 18, fillOpacity: 0.56)
                }
            }
        }
    }
}

/// Adaptive regular-width iPad two-column Liquid Glass stage for `NowPlayingView`.
/// Left column (~46%): Cover visual stage + track info + scrubber + transport controls.
/// Right column (~54%): Segmented toggle between live synced lyrics and interactive Up Next queue.
struct iPadSplitNowPlayingStage<CoverContent: View, LyricsContent: View, TransportContent: View>: View {
    enum RightPaneTab: String, CaseIterable, Identifiable {
        case lyrics = "实时同步歌词"
        case upNext = "播放队列"

        var id: String { rawValue }
    }

    @Environment(AppEnvironment.self) private var env
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    let accentPrimary: Color
    @ViewBuilder let cover: () -> CoverContent
    @ViewBuilder let lyrics: () -> LyricsContent
    @ViewBuilder let transport: () -> TransportContent

    @State private var selectedPane: RightPaneTab = .lyrics

    init(
        accentPrimary: Color = AppTheme.accentPrimary,
        @ViewBuilder cover: @escaping () -> CoverContent,
        @ViewBuilder lyrics: @escaping () -> LyricsContent,
        @ViewBuilder transport: @escaping () -> TransportContent
    ) {
        self.accentPrimary = accentPrimary
        self.cover = cover
        self.lyrics = lyrics
        self.transport = transport
    }

    /// Helper for `NowPlayingView` to determine when to present the two-column iPad split stage.
    static func prefersSplitLayout(
        horizontalSizeClass: UserInterfaceSizeClass?,
        containerSize: CGSize
    ) -> Bool {
        horizontalSizeClass == .regular
            && containerSize.width >= 720
            && containerSize.width >= containerSize.height * 0.9
    }

    var body: some View {
        GeometryReader { proxy in
            let horizontalSpacing: CGFloat = 24
            let usableWidth = max(320, proxy.size.width - horizontalSpacing)
            let isSplitWide = horizontalSizeClass == .regular && proxy.size.width >= 680

            if isSplitWide {
                let leftWidth = floor(usableWidth * 0.46)
                let rightWidth = max(260, usableWidth - leftWidth)

                HStack(alignment: .center, spacing: horizontalSpacing) {
                    // Left Column (~46%): Cover / Visual Stage + Track Info + Scrubber + Transport
                    VStack(spacing: 14) {
                        cover()
                            .frame(maxWidth: .infinity, maxHeight: .infinity)

                        transport()
                            .frame(maxWidth: .infinity)
                    }
                    .frame(width: leftWidth, height: proxy.size.height)

                    // Right Column (~54%): Liquid Glass container for Lyrics / Up Next Queue
                    rightColumnPane
                        .frame(width: rightWidth, height: proxy.size.height)
                }
                .frame(width: proxy.size.width, height: proxy.size.height)
            } else {
                // Graceful fallback if resized into narrow Slide Over / Split View
                VStack(spacing: 14) {
                    cover()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    transport()
                        .frame(maxWidth: .infinity)
                }
                .frame(width: proxy.size.width, height: proxy.size.height)
            }
        }
    }

    private var rightColumnPane: some View {
        let queueCount = env.playerService.queue.count

        return VStack(spacing: 12) {
            HStack(spacing: 10) {
                Picker("右侧面板", selection: $selectedPane) {
                    Text("实时同步歌词").tag(RightPaneTab.lyrics)
                    Text(queueCount > 0 ? "播放队列（\(queueCount)）" : "播放队列").tag(RightPaneTab.upNext)
                }
                .pickerStyle(.segmented)
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)

            Group {
                switch selectedPane {
                case .lyrics:
                    lyrics()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .padding(.horizontal, 8)
                        .padding(.bottom, 10)
                case .upNext:
                    interactiveQueueList
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .glassCard(cornerRadius: 28, fillOpacity: 0.42)
    }

    private var interactiveQueueList: some View {
        let player = env.playerService
        let entries: [(id: UUID, index: Int, track: Track)] = player.queue.enumerated().map { idx, track in
            let entryId = player.queueEntryIds.indices.contains(idx) ? player.queueEntryIds[idx] : UUID()
            return (id: entryId, index: idx, track: track)
        }

        return Group {
            if entries.isEmpty {
                ContentUnavailableView(
                    "播放队列为空",
                    systemImage: "music.note.list",
                    description: Text("选择任意歌曲开始播放后，队列将显示在这里")
                )
            } else {
                ScrollViewReader { scrollProxy in
                    VStack(spacing: 0) {
                        HStack(spacing: 10) {
                            Text("接下来播放")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(AppTheme.textSecondary)

                            Spacer()

                            if let currentIndex = player.currentIndex,
                               entries.indices.contains(currentIndex) {
                                Button {
                                    withAnimation(.easeInOut(duration: 0.25)) {
                                        scrollProxy.scrollTo(entries[currentIndex].id, anchor: .center)
                                    }
                                } label: {
                                    Label("定位当前", systemImage: "scope")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(accentPrimary)
                                }
                                .buttonStyle(.plain)
                            }

                            if entries.count > 2 {
                                Button {
                                    _ = player.shuffleRemainingQueue()
                                } label: {
                                    Label("打乱后续", systemImage: "shuffle")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(AppTheme.textSecondary)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.bottom, 8)

                        ScrollView {
                            LazyVStack(spacing: 6) {
                                ForEach(entries, id: \.id) { entry in
                                    let isCurrent = player.currentIndex == entry.index

                                    Button {
                                        player.playTrackAt(index: entry.index)
                                    } label: {
                                        HStack(spacing: 10) {
                                            Text("\(entry.index + 1)")
                                                .font(.caption2.monospacedDigit().weight(.semibold))
                                                .foregroundStyle(isCurrent ? accentPrimary : AppTheme.textTertiary)
                                                .frame(width: 22, alignment: .trailing)

                                            TrackRowContent(
                                                track: entry.track,
                                                isPlaying: isCurrent,
                                                isDownloaded: env.downloadManager.isDownloaded(entry.track)
                                            )
                                        }
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 8)
                                        .background(
                                            isCurrent ? AppTheme.surfaceRowActive : Color.clear,
                                            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        )
                                        .overlay {
                                            if isCurrent {
                                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                                    .strokeBorder(accentPrimary.opacity(0.35), lineWidth: 1)
                                            }
                                        }
                                    }
                                    .buttonStyle(.plain)
                                    .id(entry.id)
                                }
                            }
                            .padding(.horizontal, 10)
                            .padding(.bottom, 16)
                        }
                    }
                    .onAppear {
                        if let currentIndex = player.currentIndex,
                           entries.indices.contains(currentIndex) {
                            scrollProxy.scrollTo(entries[currentIndex].id, anchor: .center)
                        }
                    }
                    .onChange(of: player.currentIndex) { _, newIndex in
                        if let newIndex, entries.indices.contains(newIndex) {
                            withAnimation(.easeInOut(duration: 0.25)) {
                                scrollProxy.scrollTo(entries[newIndex].id, anchor: .center)
                            }
                        }
                    }
                }
            }
        }
    }
}
