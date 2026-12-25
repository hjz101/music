import AppKit
import MusicCore
import MusicMenuBarCore
import SwiftUI
import UniformTypeIdentifiers

@main
struct MusicMenuBarApp: App {
    @State private var store: MacCompanionStore

    init() {
        let companion = MacCompanionStore()
        _store = State(initialValue: companion)
        Task { @MainActor in
            await companion.bootstrapIfNeeded()
        }
    }

    var body: some Scene {
        MenuBarExtra {
            CompanionPopoverView(store: store)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: store.playerService.status == .playing ? "waveform" : "music.note")
                if !store.menuBarTitle.isEmpty {
                    Text(store.menuBarTitle)
                        .lineLimit(1)
                }
            }
        }
        .menuBarExtraStyle(.window)
    }
}

private enum CompanionTab: String, CaseIterable, Identifiable {
    case player = "播放"
    case search = "搜歌"
    case library = "曲库与源"
    var id: String { rawValue }
}

private struct CompanionPopoverView: View {
    @Bindable var store: MacCompanionStore
    @State private var selectedTab: CompanionTab = .player
    @State private var pluginURLInput: String = ""
    @State private var isDraggingSlider = false
    @State private var draftSeekTime: TimeInterval = 0
    @State private var isHandoffExpanded = false
    @State private var manualHandoffEndpoint: String = ""
    @State private var remoteHandoffPairCode: String = ""

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                Picker("", selection: $selectedTab) {
                    ForEach(CompanionTab.allCases) { tab in
                        Text(tab.rawValue).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                Toggle(isOn: $store.showLyricsInMenuBar) {
                    Image(systemName: "text.quote")
                }
                .toggleStyle(.button)
                .help("在菜单栏显示实时歌词")
            }
            .padding(12)

            if let msg = activeBannerMessage {
                HStack(spacing: 6) {
                    Text(msg)
                        .font(.caption)
                        .lineLimit(2)
                    Spacer()
                    if store.statusMessage != nil {
                        Button {
                            store.statusMessage = nil
                        } label: {
                            Image(systemName: "xmark")
                                .font(.caption2)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(.quaternary.opacity(0.4))
            }

            Divider()

            Group {
                switch selectedTab {
                case .player:
                    playerTab
                case .search:
                    searchTab
                case .library:
                    libraryTab
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider()

            lanHandoffCompactSection

            Divider()

            // Footer
            HStack {
                Text("欣然 · macOS 伴侣端")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("退出") {
                    NSApplication.shared.terminate(nil)
                }
                .buttonStyle(.borderless)
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .frame(width: 380, height: 500)
    }

    @ViewBuilder
    private var playerTab: some View {
        VStack(spacing: 14) {
            if let track = store.playerService.currentTrack {
                HStack(spacing: 12) {
                    AsyncImage(url: track.artworkURL) { phase in
                        if let img = phase.image {
                            img.resizable().scaledToFill()
                        } else {
                            RoundedRectangle(cornerRadius: 10)
                                .fill(.quaternary)
                                .overlay(Image(systemName: "music.note").foregroundStyle(.secondary))
                        }
                    }
                    .frame(width: 56, height: 56)
                    .clipShape(RoundedRectangle(cornerRadius: 10))

                    VStack(alignment: .leading, spacing: 3) {
                        Text(track.title)
                            .font(.headline)
                            .lineLimit(1)
                        Text(track.artist)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        if let quality = store.playerService.activeQuality {
                            Text(quality.displayName)
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(.tint.opacity(0.15), in: Capsule())
                        }
                    }
                    Spacer()
                    Button {
                        store.libraryStore.toggleFavorite(track)
                    } label: {
                        Image(systemName: store.libraryStore.isFavorite(track) ? "heart.fill" : "heart")
                            .foregroundStyle(store.libraryStore.isFavorite(track) ? .pink : .secondary)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 14)
                .padding(.top, 12)

                // Scrubber
                VStack(spacing: 4) {
                    let duration = max(1, store.playerService.duration)
                    Slider(
                        value: Binding(
                            get: { isDraggingSlider ? draftSeekTime : store.playerService.currentTime },
                            set: { draftSeekTime = $0 }
                        ),
                        in: 0...duration,
                        onEditingChanged: { editing in
                            if editing {
                                draftSeekTime = store.playerService.currentTime
                            } else {
                                store.playerService.seek(to: draftSeekTime)
                            }
                            isDraggingSlider = editing
                        }
                    )
                    HStack {
                        Text(MenuBarLabelFormatter.formatTime(isDraggingSlider ? draftSeekTime : store.playerService.currentTime))
                        Spacer()
                        Text(MenuBarLabelFormatter.formatTime(store.playerService.duration))
                    }
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 14)

                // Transport controls
                HStack(spacing: 24) {
                    Button {
                        store.playerService.cyclePlayMode()
                    } label: {
                        Image(systemName: playModeSymbol(store.playerService.playMode))
                    }
                    .buttonStyle(.plain)

                    Button {
                        store.playerService.previous()
                    } label: {
                        Image(systemName: "backward.fill")
                            .font(.title3)
                    }
                    .buttonStyle(.plain)

                    Button {
                        store.playerService.togglePlayPause()
                    } label: {
                        Image(systemName: store.playerService.status == .playing ? "pause.circle.fill" : "play.circle.fill")
                            .font(.system(size: 36))
                    }
                    .buttonStyle(.plain)

                    Button {
                        store.playerService.next()
                    } label: {
                        Image(systemName: "forward.fill")
                            .font(.title3)
                    }
                    .buttonStyle(.plain)

                    Menu {
                        ForEach(EqualizerPreset.allCases.filter { $0 != .custom }, id: \.self) { preset in
                            Button {
                                store.applyEqualizerPreset(preset)
                            } label: {
                                if store.playerService.equalizerSettings.preset == preset {
                                    Label(preset.displayName, systemImage: "checkmark")
                                } else {
                                    Text(preset.displayName)
                                }
                            }
                        }
                    } label: {
                        Image(systemName: "slider.vertical.3")
                    }
                    .menuStyle(.borderlessButton)
                    .frame(width: 24)
                }

                // Live synced lyrics list
                Divider()
                if let doc = store.playerService.lyrics, !doc.lines.isEmpty {
                    let activeIdx = doc.activeLineIndex(at: store.playerService.currentTime)
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 8) {
                                ForEach(Array(doc.lines.enumerated()), id: \.offset) { idx, line in
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(line.text)
                                            .font(idx == activeIdx ? .body.weight(.semibold) : .callout)
                                            .foregroundStyle(idx == activeIdx ? .primary : .secondary)
                                        if let trans = line.translation, !trans.isEmpty {
                                            Text(trans)
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                    .id(idx)
                                    .onTapGesture {
                                        if doc.isSynced {
                                            store.playerService.seek(to: line.time)
                                        }
                                    }
                                }
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                        }
                        .onChange(of: activeIdx) { _, newIdx in
                            if let newIdx {
                                withAnimation(.easeInOut(duration: 0.25)) {
                                    proxy.scrollTo(newIdx, anchor: .center)
                                }
                            }
                        }
                    }
                } else {
                    Spacer()
                    Text("暂无歌词")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
            } else {
                Spacer()
                Image(systemName: "music.note.house")
                    .font(.system(size: 36))
                    .foregroundStyle(.secondary)
                Text("未在播放")
                    .font(.headline)
                Text("从「搜歌」或「曲库与源」开始聆听")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("打开本地音频...") {
                    pickLocalAudioFiles()
                }
                .buttonStyle(.borderedProminent)
                Spacer()
            }
        }
    }

    @ViewBuilder
    private var searchTab: some View {
        VStack(spacing: 8) {
            HStack {
                TextField("搜索歌曲、歌手或专辑", text: $store.searchQuery)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit {
                        store.performSearch()
                    }
                Button("搜索") {
                    store.performSearch()
                }
                .disabled(store.isSearching)
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)

            if store.isSearching {
                Spacer()
                ProgressView("搜索中...")
                Spacer()
            } else if store.searchResults.isEmpty {
                Spacer()
                Text("输入关键词跨音源聚合搜歌")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
            } else {
                List(store.searchResults, id: \.macUniqueKey) { track in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(track.title).font(.subheadline.weight(.medium)).lineLimit(1)
                            Text(track.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer()
                        Button {
                            if let idx = store.searchResults.firstIndex(where: { $0.macUniqueKey == track.macUniqueKey }) {
                                store.playerService.play(tracks: store.searchResults, startIndex: idx)
                                selectedTab = .player
                            }
                        } label: {
                            Image(systemName: "play.fill")
                        }
                        .buttonStyle(.borderless)
                    }
                }
                .listStyle(.inset)
            }
        }
    }

    @ViewBuilder
    private var libraryTab: some View {
        List {
            Section("快捷导入") {
                HStack(spacing: 8) {
                    Button("导入音频") { pickLocalAudioFiles() }
                    Button("关联目录") { pickLocalFolder() }
                    Button("导入 .js 音源") { pickPluginFile() }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                HStack {
                    TextField("插件订阅 URL (.json / .js)", text: $pluginURLInput)
                        .textFieldStyle(.roundedBorder)
                        .font(.caption)
                    Button("导入") {
                        let url = pluginURLInput
                        pluginURLInput = ""
                        Task { await store.importPluginURL(url) }
                    }
                    .controlSize(.small)
                    .disabled(pluginURLInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }

            Section("已安装音源（\(store.pluginManager.installedPlugins.count)）") {
                if store.pluginManager.installedPlugins.isEmpty {
                    Text("暂未导入音源插件").font(.caption).foregroundStyle(.secondary)
                } else {
                    ForEach(store.pluginManager.installedPlugins, id: \.pluginId) { plugin in
                        HStack {
                            Text(plugin.name).font(.subheadline)
                            Spacer()
                            Text(plugin.protocolKind.rawValue.uppercased())
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }

            Section("我的收藏（\(store.libraryStore.favorites.count)）") {
                if store.libraryStore.favorites.isEmpty {
                    Text("暂无收藏歌曲").font(.caption).foregroundStyle(.secondary)
                } else {
                    ForEach(store.libraryStore.favorites, id: \.macUniqueKey) { track in
                        Button {
                            if let idx = store.libraryStore.favorites.firstIndex(where: { $0.macUniqueKey == track.macUniqueKey }) {
                                store.playerService.play(tracks: store.libraryStore.favorites, startIndex: idx)
                                selectedTab = .player
                            }
                        } label: {
                            VStack(alignment: .leading) {
                                Text(track.title).lineLimit(1)
                                Text(track.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Section("本地音频（\(store.localLibraryManager.allTracks.count)）") {
                if store.localLibraryManager.allTracks.isEmpty {
                    Text("暂无本地音频").font(.caption).foregroundStyle(.secondary)
                } else {
                    ForEach(store.localLibraryManager.allTracks, id: \.macUniqueKey) { track in
                        Button {
                            if let idx = store.localLibraryManager.allTracks.firstIndex(where: { $0.macUniqueKey == track.macUniqueKey }) {
                                store.playerService.play(tracks: store.localLibraryManager.allTracks, startIndex: idx)
                                selectedTab = .player
                            }
                        } label: {
                            VStack(alignment: .leading) {
                                Text(track.title).lineLimit(1)
                                Text(track.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .listStyle(.inset)
    }

    private var activeBannerMessage: String? {
        if let msg = store.statusMessage, !msg.isEmpty { return msg }
        if case .failed(let err) = store.playerService.status { return "播放失败：\(err)" }
        return nil
    }

    @ViewBuilder
    private var lanHandoffCompactSection: some View {
        let bridge = store.handoffBridge
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        isHandoffExpanded.toggle()
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: bridge.isRunning ? "laptopcomputer.and.iphone" : "wifi.slash")
                            .foregroundStyle(bridge.isRunning ? Color.accentColor : Color.secondary)
                        Text("局域网接力（iPhone ↔ Mac）")
                            .font(.caption.weight(.semibold))
                        Text("· \(bridge.discoveredDevices.count) 台")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Image(systemName: isHandoffExpanded ? "chevron.down" : "chevron.up")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.plain)

                Button {
                    if bridge.isRunning {
                        bridge.refreshDiscovery()
                    } else {
                        bridge.start()
                    }
                } label: {
                    Image(systemName: bridge.isRunning ? "arrow.clockwise" : "play.fill")
                        .font(.caption2)
                }
                .buttonStyle(.borderless)
                .help(bridge.isRunning ? "刷新附近 iPhone / iPad" : "启动局域网接力")
            }

            if isHandoffExpanded {
                VStack(alignment: .leading, spacing: 6) {
                    if let endpoint = bridge.localEndpointString {
                        HStack(spacing: 6) {
                            Text("本机：\(endpoint)")
                                .font(.system(.caption2, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                            Spacer()
                            Toggle("配对码 \(bridge.pairCode)", isOn: Binding(
                                get: { bridge.requirePairCode },
                                set: { bridge.requirePairCode = $0 }
                            ))
                            .toggleStyle(.checkbox)
                            .controlSize(.mini)
                            .font(.caption2)
                        }
                    }

                    if bridge.discoveredDevices.isEmpty {
                        Text("正在发现同一 Wi-Fi 下的 iPhone / iPad…")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(bridge.discoveredDevices) { device in
                            HStack(spacing: 6) {
                                Image(systemName: device.role.systemImage)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(device.name)
                                        .font(.caption.weight(.medium))
                                        .lineLimit(1)
                                    if let title = device.nowPlayingTitle, !title.isEmpty {
                                        Text(title)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                }
                                Spacer()
                                Button {
                                    Task {
                                        await store.handoffCurrentTrackToDevice(device, pairCodeOverride: remoteHandoffPairCode)
                                    }
                                } label: {
                                    Image(systemName: "arrow.up.right.circle")
                                }
                                .buttonStyle(.borderless)
                                .disabled(store.playerService.currentTrack == nil || bridge.isSendingCommand)
                                .help("接力当前歌曲到 \(device.name)")

                                Button {
                                    Task {
                                        _ = await bridge.sendCommand(.previousTrack, to: device, pairCodeOverride: remoteHandoffPairCode)
                                    }
                                } label: {
                                    Image(systemName: "backward.fill")
                                }
                                .buttonStyle(.borderless)

                                Button {
                                    Task {
                                        _ = await bridge.sendCommand(.togglePlayPause, to: device, pairCodeOverride: remoteHandoffPairCode)
                                    }
                                } label: {
                                    Image(systemName: device.isPlaying ? "pause.fill" : "play.fill")
                                }
                                .buttonStyle(.borderless)

                                Button {
                                    Task {
                                        _ = await bridge.sendCommand(.nextTrack, to: device, pairCodeOverride: remoteHandoffPairCode)
                                    }
                                } label: {
                                    Image(systemName: "forward.fill")
                                }
                                .buttonStyle(.borderless)
                            }
                            .padding(.vertical, 2)
                        }
                    }

                    HStack(spacing: 4) {
                        TextField("iPhone IP:端口", text: $manualHandoffEndpoint)
                            .textFieldStyle(.roundedBorder)
                            .font(.caption2)
                        TextField("配对码", text: $remoteHandoffPairCode)
                            .textFieldStyle(.roundedBorder)
                            .font(.caption2)
                            .frame(width: 56)
                        Button("探测") {
                            let target = manualHandoffEndpoint
                            let code = remoteHandoffPairCode
                            Task {
                                let res = await bridge.sendCommand(.requestStatus, toManualEndpoint: target, pairCodeOverride: code)
                                if case .failure(let err) = res {
                                    store.statusMessage = "接力探测失败：\(err.localizedDescription)"
                                }
                            }
                        }
                        .controlSize(.mini)
                        .disabled(manualHandoffEndpoint.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                .padding(.top, 2)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(.quaternary.opacity(0.25))
    }

    private func playModeSymbol(_ mode: PlayMode) -> String {
        switch mode {
        case .sequential: return "text.line.first.and.arrowtriangle.forward"
        case .loopAll: return "repeat"
        case .loopOne: return "repeat.1"
        case .shuffle: return "shuffle"
        }
    }

    private func pickLocalAudioFiles() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.audio]
        panel.level = .floating
        NSApp.activate(ignoringOtherApps: true)
        panel.begin { response in
            guard response == .OK else { return }
            let urls = panel.urls
            Task { @MainActor in
                await store.importLocalAudio(urls: urls)
            }
        }
    }

    private func pickLocalFolder() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.level = .floating
        NSApp.activate(ignoringOtherApps: true)
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            Task { @MainActor in
                await store.importLocalFolder(url: url)
            }
        }
    }

    private func pickPluginFile() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.javaScript, .sourceCode]
        panel.level = .floating
        NSApp.activate(ignoringOtherApps: true)
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            Task { @MainActor in
                await store.importPluginFile(url: url)
            }
        }
    }
}

private extension Track {
    var macUniqueKey: String { "\(sourceId)::\(id)" }
}
