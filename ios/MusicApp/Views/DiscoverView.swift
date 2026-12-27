import MusicCore
import SwiftUI
import UIKit

struct DiscoverView: View {
    @Environment(AppEnvironment.self) private var env

    private enum DiscoverViewMode: String {
        case universe
        case moodCompass
        case classic
    }

    private enum UniverseContentMode: String, CaseIterable {
        case tracks = "热歌星图"
        case playlists = "歌单星图"
    }

    private enum DiscoverTab: String, CaseIterable {
        case topLists = "排行榜"
        case recommend = "推荐歌单"
    }

    @AppStorage("com.hjz101.music.discoverViewMode") private var viewModeRaw: String = DiscoverViewMode.universe.rawValue
    @State private var universeContentMode: UniverseContentMode = .tracks
    @State private var selectedSourceId: String?
    @State private var activeTab: DiscoverTab = .topLists
    @State private var topListGroups: [TopListGroup] = []
    @State private var recommendSheets: [RemotePlaylist] = []
    @State private var recommendPage = 1
    @State private var recommendIsEnd = true
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var loadGeneration: UInt64 = 0
    @State private var forgottenPicks: [ForgottenTrackPick] = []

    // 2.5D Universe & Mood Compass state
    @State private var universeTracks: [Track] = []
    @State private var universeLoading = false
    @State private var universeGeneration: UInt64 = 0
    @State private var universeSeed: UInt64 = 1
    @State private var universePanOffset: CGSize = .zero
    @State private var selectedUniversePlaylist: RemotePlaylist?
    @State private var universeStatusToast: String?
    @State private var moodCoordinate: CGPoint = CGPoint(x: 0.36, y: -0.32)

    private var viewMode: DiscoverViewMode {
        DiscoverViewMode(rawValue: viewModeRaw) ?? .universe
    }

    private struct DiscoverPlatformScope: Identifiable {
        let id: String
        let title: String
        let providers: [any MusicSourceProvider]
        var capabilities: SourceCapabilities {
            providers.reduce(into: SourceCapabilities()) { $0.formUnion($1.capabilities) }
        }
    }

    private var discoverProviders: [any MusicSourceProvider] {
        env.pluginManager.officialFirstCatalogProviders().filter {
            $0.capabilities.contains(.topList) || $0.capabilities.contains(.recommendSheets)
        }
    }

    private var discoverScopes: [DiscoverPlatformScope] {
        var order: [String] = []
        var titles: [String: String] = [:]
        var map: [String: [any MusicSourceProvider]] = [:]
        for p in discoverProviders {
            let key: String
            let title: String
            if let officialFirst = p as? OfficialFirstPlatformProvider {
                key = "platform::\(officialFirst.platform.code)"
                title = officialFirst.platform.displayName
            } else if let cr3 = p as? CR3ProviderHandle {
                let plat = cr3.descriptorInfo.platformCode
                key = "platform::\(plat.code)"
                title = plat.displayName
            } else if let mf = p as? MusicFreePluginAdapter {
                let plat = PlatformCode.normalize(mf.metadata.platformName ?? mf.displayName)
                if case .custom = plat {
                    key = "source::\(p.sourceId)"
                    title = p.displayName
                } else {
                    key = "platform::\(plat.code)"
                    title = plat.displayName
                }
            } else {
                key = "source::\(p.sourceId)"
                title = p.displayName
            }
            if map[key] == nil {
                order.append(key)
                titles[key] = title
                map[key] = []
            }
            map[key]?.append(p)
        }
        return order.compactMap { k in
            guard let list = map[k], let t = titles[k], !list.isEmpty else { return nil }
            return DiscoverPlatformScope(id: k, title: t, providers: list)
        }
    }

    private var activeScope: DiscoverPlatformScope? {
        if let id = selectedSourceId, let found = discoverScopes.first(where: { $0.id == id }) {
            return found
        }
        return discoverScopes.first
    }

    private var fallbackLocalUniverseTracks: [Track] {
        var merged: [Track] = []
        var seen = Set<String>()
        let sources = forgottenPicks.map(\.track)
            + env.libraryStore.favorites
            + env.libraryStore.playHistory
            + env.localLibraryManager.allTracks
        for t in sources {
            let key = "\(t.sourceId)::\(t.id)"
            if seen.insert(key).inserted {
                merged.append(t)
                if merged.count >= 42 { break }
            }
        }
        return merged
    }

    private var activeUniverseItems: [UniverseCoverItem] {
        if universeContentMode == .playlists && !recommendSheets.isEmpty {
            return Array(recommendSheets.prefix(42)).enumerated().map { idx, sheet in
                UniverseCoverItem(
                    id: "pl::\(sheet.sourceId)::\(sheet.id)",
                    title: sheet.title,
                    subtitle: sheet.artist ?? (sheet.worksNum.map { "\($0) 首" } ?? "推荐歌单"),
                    artworkURL: sheet.artworkURL,
                    seed: "\(sheet.title)-\(sheet.id)",
                    isPuzzle: idx % 7 == 3,
                    isPlaying: false,
                    payload: .playlist(sheet)
                )
            }
        }
        let tracks = universeTracks.isEmpty ? fallbackLocalUniverseTracks : universeTracks
        let forgottenKeys = Set(forgottenPicks.map { "\($0.track.sourceId)::\($0.track.id)" })
        let current = env.playerService.currentTrack
        return Array(tracks.prefix(48)).enumerated().map { idx, track in
            let key = "\(track.sourceId)::\(track.id)"
            let playing = current?.id == track.id && current?.sourceId == track.sourceId
            return UniverseCoverItem(
                id: "trk::\(key)",
                title: track.title,
                subtitle: track.artist,
                artworkURL: track.artworkURL,
                seed: "\(track.title)-\(track.artist)",
                isPuzzle: forgottenKeys.contains(key) || (idx > 0 && idx % 7 == 4),
                isPlaying: playing,
                payload: .track(track)
            )
        }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                PastelMeshBackground(
                    artworkURL: env.playerService.currentTrack?.artworkURL,
                    artworkOpacity: viewMode == .classic ? 0.14 : 0.22
                )

                switch viewMode {
                case .universe:
                    universeDiscoverBody
                case .moodCompass:
                    moodCompassDiscoverBody
                case .classic:
                    classicDiscoverBody
                }
            }
            .navigationTitle(viewMode == .classic ? "发现" : "")
            .toolbar(viewMode == .classic ? .visible : .hidden, for: .navigationBar)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                if viewMode == .classic {
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu {
                            Button {
                                withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                                    viewModeRaw = DiscoverViewMode.universe.rawValue
                                }
                            } label: {
                                Label("2.5D 音乐星图", systemImage: "sparkles")
                            }
                            Button {
                                withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                                    viewModeRaw = DiscoverViewMode.moodCompass.rawValue
                                }
                            } label: {
                                Label("心境漫游罗盘", systemImage: "safari")
                            }
                        } label: {
                            Label("漫游模式", systemImage: "sparkles")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(AppTheme.accentPrimary)
                        }
                    }
                }
            }
            .navigationDestination(item: $selectedUniversePlaylist) { sheet in
                RemotePlaylistDetailView(playlist: sheet)
            }
            .task(id: "\(activeScope?.id ?? "")-\(effectiveTab.rawValue)-\(viewModeRaw)") {
                if viewMode == .classic {
                    await loadContent(reset: true)
                } else {
                    await loadUniverseContent(forceRefresh: false)
                }
            }
            .task(id: "\(activeScope?.id ?? "")-\(universeContentMode.rawValue)") {
                if viewMode == .universe {
                    await loadUniverseContent(forceRefresh: false)
                }
            }
            .task(id: forgottenPicksFingerprint) {
                refreshForgottenPicks()
            }
        }
    }

    // MARK: - 2.5D Music Universe Mode

    private var universeDiscoverBody: some View {
        let items = activeUniverseItems
        return ZStack {
            if items.isEmpty && !universeLoading {
                VStack(spacing: 14) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 44))
                        .foregroundStyle(AppTheme.primaryGradient)
                    Text("音乐星图暂无曲目")
                        .font(.title3.bold())
                        .foregroundStyle(AppTheme.textPrimary)
                    Text("导入音源插件、收藏歌曲或添加本地音乐后，这里会为你铺开可自由漫游的 2.5D 音乐星图。")
                        .font(.subheadline)
                        .foregroundStyle(AppTheme.textSecondary)
                        .multilineTextAlignment(.center)
                    if !discoverProviders.isEmpty {
                        Button {
                            Task { await loadUniverseContent(forceRefresh: true) }
                        } label: {
                            Label("重新加载", systemImage: "arrow.clockwise")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(AppTheme.accentInkForeground)
                                .padding(.horizontal, 18)
                                .padding(.vertical, 10)
                                .background(AppTheme.accentInk, in: Capsule())
                        }
                        .buttonStyle(TactileScaleButtonStyle())
                    }
                }
                .padding(28)
                .glassCard(cornerRadius: 24)
                .padding(.horizontal, 24)
            } else {
                MusicUniverseCanvasView(
                    items: items,
                    shuffleSeed: universeSeed,
                    panOffset: $universePanOffset,
                    onSelect: handleUniverseSelection
                )
                .ignoresSafeArea()
            }

            // Top floating minimal overlay (matches reference video)
            VStack {
                HStack(alignment: .center, spacing: 10) {
                    if universeLoading {
                        HStack(spacing: 6) {
                            ProgressView()
                                .controlSize(.mini)
                                .tint(AppTheme.textPrimary)
                            Text("加载星图…")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(AppTheme.textSecondary)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(.ultraThinMaterial, in: Capsule())
                        .overlay(Capsule().strokeBorder(AppTheme.borderHairline, lineWidth: 0.7))
                    } else if let toast = universeStatusToast {
                        Text(toast)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(AppTheme.textPrimary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(.ultraThinMaterial, in: Capsule())
                            .overlay(Capsule().strokeBorder(AppTheme.borderHairline, lineWidth: 0.7))
                            .transition(.opacity.combined(with: .scale(scale: 0.94)))
                    }

                    Spacer()

                    HStack(spacing: 10) {
                        Menu {
                            Button {
                                Task { await refreshUniverseShuffle() }
                            } label: {
                                Label("换一批星图", systemImage: "arrow.triangle.2.circlepath")
                            }

                            Section("星图内容") {
                                ForEach(UniverseContentMode.allCases, id: \.self) { mode in
                                    Button {
                                        universeContentMode = mode
                                        withAnimation(.spring(response: 0.45, dampingFraction: 0.85)) {
                                            universePanOffset = .zero
                                        }
                                        showUniverseToast("已切换至\(mode.rawValue)")
                                    } label: {
                                        if universeContentMode == mode {
                                            Label(mode.rawValue, systemImage: "checkmark")
                                        } else {
                                            Text(mode.rawValue)
                                        }
                                    }
                                }
                            }

                            if discoverScopes.count > 1 {
                                Section("音源平台") {
                                    ForEach(discoverScopes) { scope in
                                        Button {
                                            selectedSourceId = scope.id
                                            universeTracks = []
                                            withAnimation(.spring(response: 0.45, dampingFraction: 0.85)) {
                                                universePanOffset = .zero
                                            }
                                            showUniverseToast("音源：\(scope.title)")
                                        } label: {
                                            if activeScope?.id == scope.id {
                                                Label(scope.title, systemImage: "checkmark")
                                            } else {
                                                Text(scope.title)
                                            }
                                        }
                                    }
                                }
                            }

                            Section("发现模式") {
                                Button {
                                    withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                                        viewModeRaw = DiscoverViewMode.moodCompass.rawValue
                                    }
                                } label: {
                                    Label("心境漫游罗盘", systemImage: "safari")
                                }
                                Button {
                                    withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                                        viewModeRaw = DiscoverViewMode.classic.rawValue
                                    }
                                } label: {
                                    Label("经典榜单与歌单", systemImage: "square.grid.2x2")
                                }
                            }
                        } label: {
                            Image(systemName: "sparkles")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(AppTheme.textPrimary)
                                .frame(width: 40, height: 40)
                                .background(.ultraThinMaterial, in: Circle())
                                .background(AppTheme.surfacePill.opacity(0.65), in: Circle())
                                .overlay(Circle().strokeBorder(AppTheme.borderHairline, lineWidth: 0.8))
                                .shadow(color: AppTheme.softShadow, radius: 10, y: 4)
                        }
                        .accessibilityLabel("星图选项与模式切换")

                        Button {
                            recenterOrRoamUniverse(items: items)
                        } label: {
                            Image(systemName: "scope")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(AppTheme.textPrimary)
                                .frame(width: 40, height: 40)
                                .background(.ultraThinMaterial, in: Circle())
                                .background(AppTheme.surfacePill.opacity(0.65), in: Circle())
                                .overlay(Circle().strokeBorder(AppTheme.borderHairline, lineWidth: 0.8))
                                .shadow(color: AppTheme.softShadow, radius: 10, y: 4)
                        }
                        .buttonStyle(TactileScaleButtonStyle(pressedScale: 0.9))
                        .accessibilityLabel("回正中心或随机漫游")
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 8)

                Spacer()
            }
        }
    }

    private func handleUniverseSelection(_ item: UniverseCoverItem) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        switch item.payload {
        case .track(let track):
            let queue = universeTracks.isEmpty ? fallbackLocalUniverseTracks : universeTracks
            if let idx = queue.firstIndex(where: { $0.sourceId == track.sourceId && $0.id == track.id }) {
                env.playerService.play(tracks: queue, startIndex: idx)
            } else {
                env.playerService.play(tracks: [track], startIndex: 0)
            }
        case .playlist(let sheet):
            selectedUniversePlaylist = sheet
        }
    }

    private func recenterOrRoamUniverse(items: [UniverseCoverItem]) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        let distanceFromCenter = hypot(universePanOffset.width, universePanOffset.height)
        if distanceFromCenter > 48 || items.count <= 1 {
            withAnimation(.spring(response: 0.55, dampingFraction: 0.84)) {
                universePanOffset = .zero
            }
            showUniverseToast("已回到星图中心")
        } else {
            let layout = MusicUniverseLayout.positions(count: items.count, seed: universeSeed)
            if let target = layout.dropFirst().randomElement() {
                withAnimation(.spring(response: 0.65, dampingFraction: 0.84)) {
                    universePanOffset = CGSize(width: -target.x, height: -target.y)
                }
            }
        }
    }

    private func refreshUniverseShuffle() async {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        universeSeed &+= 1
        withAnimation(.spring(response: 0.55, dampingFraction: 0.84)) {
            universePanOffset = .zero
        }
        if !universeTracks.isEmpty && universeContentMode == .tracks {
            universeTracks.shuffle()
            showUniverseToast("已刷新星图排布")
        } else {
            await loadUniverseContent(forceRefresh: true)
            showUniverseToast("已更新音乐星图")
        }
    }

    private func showUniverseToast(_ text: String) {
        withAnimation(.easeInOut(duration: 0.2)) {
            universeStatusToast = text
        }
        Task {
            try? await Task.sleep(for: .seconds(1.8))
            await MainActor.run {
                if universeStatusToast == text {
                    withAnimation(.easeInOut(duration: 0.25)) {
                        universeStatusToast = nil
                    }
                }
            }
        }
    }

    private func loadUniverseContent(forceRefresh: Bool) async {
        guard !AppExperienceModesStore.isOffline else { return }
        guard let scope = activeScope else { return }
        if universeContentMode == .playlists {
            if !forceRefresh && !recommendSheets.isEmpty { return }
            universeLoading = true
            defer { universeLoading = false }
            let candidates = scope.providers.filter { $0.capabilities.contains(.recommendSheets) }
            var fetched: [RemotePlaylist] = []
            var seen = Set<String>()
            for provider in candidates {
                if let res = try? await provider.fetchRecommendSheets(tag: nil, page: 1) {
                    for p in res.playlists where seen.insert(p.id).inserted {
                        fetched.append(p)
                    }
                }
                if fetched.count >= 36 { break }
            }
            if !fetched.isEmpty {
                recommendSheets = fetched
            }
            return
        }

        if !forceRefresh && !universeTracks.isEmpty { return }
        universeGeneration &+= 1
        let gen = universeGeneration
        universeLoading = true
        defer {
            if universeGeneration == gen {
                universeLoading = false
            }
        }

        let candidates = scope.providers.filter { $0.capabilities.contains(.topList) }
        var collected: [Track] = []
        var seen = Set<String>()

        // Mix in forgotten picks first so personal favorites appear as puzzle highlights
        for pick in forgottenPicks.prefix(6) {
            let key = "\(pick.track.sourceId)::\(pick.track.id)"
            if seen.insert(key).inserted {
                collected.append(pick.track)
            }
        }

        for provider in candidates {
            guard !Task.isCancelled, universeGeneration == gen else { return }
            guard let groups = try? await provider.fetchTopLists() else { continue }
            let summaries = groups.flatMap(\.lists)
            guard !summaries.isEmpty else { continue }

            // Sample up to 2 distinct charts for a rich 35-48 track universe
            let chosenCharts = Array(summaries.prefix(2))
            for chart in chosenCharts {
                guard !Task.isCancelled, universeGeneration == gen else { return }
                if let detail = try? await provider.fetchTopListDetail(list: chart, page: 1) {
                    for track in detail.tracks {
                        let key = "\(track.sourceId)::\(track.id)"
                        if seen.insert(key).inserted {
                            collected.append(track)
                            if collected.count >= 48 { break }
                        }
                    }
                }
                if collected.count >= 48 { break }
            }
            if collected.count >= 24 { break }
        }

        guard !Task.isCancelled, universeGeneration == gen else { return }
        if !collected.isEmpty {
            universeTracks = collected.shuffled()
        }
    }

    // MARK: - 2D Mood Compass Mode

    private var moodPoolTracks: [Track] {
        let primary = universeTracks.isEmpty ? fallbackLocalUniverseTracks : universeTracks
        if !primary.isEmpty { return primary }
        return env.libraryStore.favorites + env.libraryStore.playHistory + env.localLibraryManager.allTracks
    }

    private var moodCompassDiscoverBody: some View {
        let pool = moodPoolTracks
        let matched = MoodCompassEngine.rankedTracks(from: pool, around: moodCoordinate)
        let moodTitle = MoodCompassEngine.label(for: moodCoordinate)
        let moodTint = MoodCompassEngine.tint(for: moodCoordinate)

        return ZStack {
            RadialGradient(
                colors: [moodTint.opacity(0.26), moodTint.opacity(0.06), Color.clear],
                center: UnitPoint(
                    x: 0.5 + moodCoordinate.x * 0.25,
                    y: 0.48 + moodCoordinate.y * 0.22
                ),
                startRadius: 20,
                endRadius: 320
            )
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .animation(.easeOut(duration: 0.35), value: moodCoordinate)

            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("心境漫游")
                            .font(.title2.bold())
                            .foregroundStyle(AppTheme.textPrimary)
                        Text(moodTitle)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(moodTint)
                    }

                    Spacer()

                    HStack(spacing: 10) {
                        Menu {
                            Section("发现模式") {
                                Button {
                                    withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                                        viewModeRaw = DiscoverViewMode.universe.rawValue
                                    }
                                } label: {
                                    Label("2.5D 音乐星图", systemImage: "sparkles")
                                }
                                Button {
                                    withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                                        viewModeRaw = DiscoverViewMode.classic.rawValue
                                    }
                                } label: {
                                    Label("经典榜单与歌单", systemImage: "square.grid.2x2")
                                }
                            }

                            if discoverScopes.count > 1 {
                                Section("音源平台") {
                                    ForEach(discoverScopes) { scope in
                                        Button {
                                            selectedSourceId = scope.id
                                            universeTracks = []
                                            Task { await loadUniverseContent(forceRefresh: true) }
                                        } label: {
                                            if activeScope?.id == scope.id {
                                                Label(scope.title, systemImage: "checkmark")
                                            } else {
                                                Text(scope.title)
                                            }
                                        }
                                    }
                                }
                            }
                        } label: {
                            Image(systemName: "sparkles")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(AppTheme.textPrimary)
                                .frame(width: 40, height: 40)
                                .background(.ultraThinMaterial, in: Circle())
                                .background(AppTheme.surfacePill.opacity(0.65), in: Circle())
                                .overlay(Circle().strokeBorder(AppTheme.borderHairline, lineWidth: 0.8))
                                .shadow(color: AppTheme.softShadow, radius: 10, y: 4)
                        }

                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            let angle = Double.random(in: 0..<(2 * .pi))
                            let radius = Double.random(in: 0.35...0.78)
                            withAnimation(.spring(response: 0.52, dampingFraction: 0.8)) {
                                moodCoordinate = CGPoint(x: cos(angle) * radius, y: sin(angle) * radius)
                            }
                        } label: {
                            Image(systemName: "scope")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(AppTheme.textPrimary)
                                .frame(width: 40, height: 40)
                                .background(.ultraThinMaterial, in: Circle())
                                .background(AppTheme.surfacePill.opacity(0.65), in: Circle())
                                .overlay(Circle().strokeBorder(AppTheme.borderHairline, lineWidth: 0.8))
                                .shadow(color: AppTheme.softShadow, radius: 10, y: 4)
                        }
                        .buttonStyle(TactileScaleButtonStyle(pressedScale: 0.9))
                        .accessibilityLabel("随机心境")
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 10)

                Spacer(minLength: 8)

                if matched.isEmpty && !universeLoading {
                    VStack(spacing: 12) {
                        Image(systemName: "safari")
                            .font(.system(size: 40))
                            .foregroundStyle(AppTheme.primaryGradient)
                        Text("暂无可漫游曲目")
                            .font(.headline)
                            .foregroundStyle(AppTheme.textPrimary)
                        Text("导入音源插件或添加收藏与本地音乐后即可开启心境漫游")
                            .font(.caption)
                            .foregroundStyle(AppTheme.textSecondary)
                            .multilineTextAlignment(.center)
                    }
                    .padding(24)
                    .glassCard(cornerRadius: 24)
                    .padding(.horizontal, 24)
                } else {
                    MoodCompassRadarView(
                        coordinate: $moodCoordinate,
                        tracks: Array(matched.prefix(6)),
                        currentTrack: env.playerService.currentTrack,
                        moodTint: moodTint,
                        onSelectTrack: { track in
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            if let idx = matched.firstIndex(where: { $0.sourceId == track.sourceId && $0.id == track.id }) {
                                env.playerService.play(tracks: matched, startIndex: idx)
                            } else {
                                env.playerService.play(tracks: [track], startIndex: 0)
                            }
                        }
                    )
                }

                Spacer(minLength: 10)

                if !matched.isEmpty {
                    Button {
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        env.playerService.play(tracks: matched, startIndex: 0)
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "play.fill")
                                .font(.caption.bold())
                            Text("连播「\(moodTitle)」 · \(min(matched.count, 20)) 首")
                                .font(.subheadline.weight(.semibold))
                        }
                        .foregroundStyle(AppTheme.accentInkForeground)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 11)
                        .background(AppTheme.accentInk, in: Capsule())
                        .shadow(color: moodTint.opacity(0.28), radius: 14, y: 6)
                    }
                    .buttonStyle(TactileScaleButtonStyle())
                    .padding(.bottom, env.playerService.currentTrack == nil ? 98 : 158)
                } else {
                    Spacer().frame(height: 120)
                }
            }
        }
    }

    // MARK: - Classic Discover Mode

    @ViewBuilder
    private var classicDiscoverBody: some View {
        if discoverProviders.isEmpty {
            ScrollView(showsIndicators: false) {
                VStack(spacing: 18) {
                    if !forgottenPicks.isEmpty {
                        forgottenTracksSection
                    }
                    VStack(spacing: 14) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 46))
                            .foregroundStyle(AppTheme.primaryGradient)
                        Text("暂无支持榜单或推荐的插件")
                            .font(.title3.bold())
                            .foregroundStyle(AppTheme.textPrimary)
                        Text("前往底部「音源」页导入支持排行榜或推荐歌单的 CR3 / MusicFree 插件后即可在此发现新歌。")
                            .font(.subheadline)
                            .foregroundStyle(AppTheme.textSecondary)
                            .multilineTextAlignment(.center)
                    }
                    .padding(28)
                    .glassCard(cornerRadius: 24)
                }
                .padding(.horizontal, 18)
                .padding(.top, 12)
                .padding(.bottom, env.playerService.currentTrack == nil ? 96 : 156)
            }
        } else {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    if !forgottenPicks.isEmpty {
                        forgottenTracksSection
                    }

                    sourceSelectorStrip

                    if let scope = activeScope,
                       scope.capabilities.contains(.topList) && scope.capabilities.contains(.recommendSheets) {
                        Picker("发现模式", selection: $activeTab) {
                            ForEach(DiscoverTab.allCases, id: \.self) { tab in
                                Text(tab.rawValue).tag(tab)
                            }
                        }
                        .pickerStyle(.segmented)
                    }

                    if let errorMessage {
                        Text(errorMessage)
                            .font(.footnote)
                            .foregroundStyle(AppTheme.accentRose)
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .glassCard(cornerRadius: 16)
                    }

                    if isLoading && currentIsEmpty {
                        HStack {
                            Spacer()
                            ProgressView().tint(AppTheme.accentInk)
                            Spacer()
                        }
                        .padding(.vertical, 48)
                    } else if effectiveTab == .topLists {
                        topListsSection
                    } else {
                        recommendSheetsSection
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 8)
                .padding(.bottom, env.playerService.currentTrack == nil ? 96 : 156)
            }
            .refreshable {
                await loadContent(reset: true)
            }
        }
    }

    private var forgottenPicksFingerprint: String {
        let favHead = env.libraryStore.favorites.first.map { "\($0.sourceId)::\($0.id)" } ?? ""
        let plMod = env.libraryStore.playlists.map(\.updatedAt.timeIntervalSinceReferenceDate).reduce(0, +)
        return "\(env.libraryStore.historyRevision)|\(env.libraryStore.favorites.count)|\(favHead)|\(env.libraryStore.playlists.count)|\(plMod)|\(env.localLibraryManager.allTracks.count)|\(env.curationStore.revision)"
    }

    private func refreshForgottenPicks() {
        let meta = env.libraryStore.fetchPlayHistoryMetadata()
        let pool = (env.libraryStore.favorites
            + env.libraryStore.playlists.flatMap { $0.decodedTracks() }
            + env.localLibraryManager.allTracks)
            .filter { !env.curationStore.isExcludedFromShuffle($0) }
        forgottenPicks = ForgottenTracksRecommender.recommend(
            candidates: pool,
            lastPlayedAtByKey: meta.lastPlayedByKey,
            playCountByKey: meta.playCountByKey,
            ratingByKey: env.curationStore.ratingsByTrackKey,
            minDormantDays: 30,
            limit: 6
        )
    }

    private var forgottenTracksSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("尘封老歌 · 每日重温", systemImage: "clock.arrow.circlepath")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                Spacer()
                Button {
                    env.playerService.play(tracks: forgottenPicks.map(\.track), startIndex: 0)
                } label: {
                    Text("重温全部")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppTheme.accentPrimary)
                }
                .buttonStyle(.plain)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(Array(forgottenPicks.enumerated()), id: \.element.id) { idx, pick in
                        Button {
                            env.playerService.play(tracks: forgottenPicks.map(\.track), startIndex: idx)
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                ArtworkView(
                                    url: pick.track.artworkURL,
                                    seed: "\(pick.track.title)-\(pick.track.artist)",
                                    cornerRadius: 12,
                                    iconSize: 20
                                )
                                .frame(width: 112, height: 112)
                                Text(pick.track.title)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(AppTheme.textPrimary)
                                    .lineLimit(1)
                                Text(pick.reasonText)
                                    .font(.caption2)
                                    .foregroundStyle(AppTheme.textSecondary)
                                    .lineLimit(1)
                            }
                            .frame(width: 112)
                        }
                        .buttonStyle(TactileScaleButtonStyle())
                    }
                }
            }
        }
        .padding(14)
        .glassCard(cornerRadius: 20)
    }

    private var effectiveTab: DiscoverTab {
        guard let scope = activeScope else { return activeTab }
        if activeTab == .topLists && !scope.capabilities.contains(.topList) && scope.capabilities.contains(.recommendSheets) {
            return .recommend
        }
        if activeTab == .recommend && !scope.capabilities.contains(.recommendSheets) && scope.capabilities.contains(.topList) {
            return .topLists
        }
        return activeTab
    }

    private var currentIsEmpty: Bool {
        effectiveTab == .topLists ? topListGroups.isEmpty : recommendSheets.isEmpty
    }

    private var sourceSelectorStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(discoverScopes) { scope in
                    let selected = activeScope?.id == scope.id
                    Button {
                        selectedSourceId = scope.id
                    } label: {
                        Text(scope.providers.count > 1 ? "\(scope.title) · \(scope.providers.count)" : scope.title)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(selected ? AppTheme.accentInkForeground : AppTheme.textSecondary)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .background(selected ? AppTheme.accentInk : AppTheme.surfacePill, in: Capsule())
                            .overlay(
                                Capsule().strokeBorder(selected ? Color.clear : AppTheme.borderHairline, lineWidth: 0.8)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 2)
        }
    }

    private var topListsSection: some View {
        VStack(alignment: .leading, spacing: 20) {
            if topListGroups.isEmpty && !isLoading {
                ContentUnavailableView(
                    "暂无榜单数据",
                    systemImage: "chart.line.uptrend.xyaxis",
                    description: Text("下拉刷新或切换其他音源插件")
                )
            } else {
                let columns = [
                    GridItem(.flexible(), spacing: 14),
                    GridItem(.flexible(), spacing: 14)
                ]
                ForEach(topListGroups) { group in
                    VStack(alignment: .leading, spacing: 10) {
                        GlassSectionHeader(title: group.title)
                        LazyVGrid(columns: columns, spacing: 14) {
                            ForEach(group.lists) { item in
                                NavigationLink {
                                    TopListDetailView(topList: item)
                                } label: {
                                    VStack(alignment: .leading, spacing: 8) {
                                        ArtworkView(
                                            url: item.artworkURL,
                                            seed: item.title,
                                            cornerRadius: 16,
                                            icon: "chart.bar.fill",
                                            iconSize: 30,
                                            ambientShadow: true
                                        )
                                        .aspectRatio(1, contentMode: .fit)

                                        Text(item.title)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(AppTheme.textPrimary)
                                            .lineLimit(1)

                                        if let desc = item.description, !desc.isEmpty {
                                            Text(desc)
                                                .font(.caption2)
                                                .foregroundStyle(AppTheme.textSecondary)
                                                .lineLimit(1)
                                        }
                                    }
                                    .padding(10)
                                    .glassCard(cornerRadius: 20)
                                }
                                .buttonStyle(TactileScaleButtonStyle())
                            }
                        }
                    }
                }
            }
        }
    }

    private var recommendSheetsSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            if recommendSheets.isEmpty && !isLoading {
                ContentUnavailableView(
                    "暂无推荐歌单",
                    systemImage: "music.note.list",
                    description: Text("下拉刷新或切换其他音源插件")
                )
            } else {
                let columns = [
                    GridItem(.flexible(), spacing: 14),
                    GridItem(.flexible(), spacing: 14)
                ]
                LazyVGrid(columns: columns, spacing: 14) {
                    ForEach(recommendSheets, id: \.self) { sheet in
                        NavigationLink {
                            RemotePlaylistDetailView(playlist: sheet)
                        } label: {
                            VStack(alignment: .leading, spacing: 8) {
                                ZStack(alignment: .bottomTrailing) {
                                    ArtworkView(
                                        url: sheet.artworkURL,
                                        seed: sheet.title,
                                        cornerRadius: 16,
                                        icon: "music.note.list",
                                        iconSize: 30,
                                        ambientShadow: true
                                    )
                                    .aspectRatio(1, contentMode: .fit)

                                    if let count = sheet.worksNum {
                                        Text("\(count) 首")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(AppTheme.textPrimary)
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 3)
                                            .background(AppTheme.surfacePill, in: Capsule())
                                            .padding(8)
                                    }
                                }
                                Text(sheet.title)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(AppTheme.textPrimary)
                                    .lineLimit(2)
                                if let artist = sheet.artist, !artist.isEmpty {
                                    Text(artist)
                                        .font(.caption2)
                                        .foregroundStyle(AppTheme.textSecondary)
                                        .lineLimit(1)
                                }
                            }
                            .padding(10)
                            .glassCard(cornerRadius: 20)
                        }
                        .buttonStyle(TactileScaleButtonStyle())
                    }
                }

                if !recommendIsEnd {
                    Button {
                        Task { await loadContent(reset: false) }
                    } label: {
                        HStack {
                            Spacer()
                            if isLoading {
                                ProgressView().tint(AppTheme.accentInk)
                            } else {
                                Text("加载更多推荐歌单")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(AppTheme.accentPrimary)
                            }
                            Spacer()
                        }
                        .padding(.vertical, 12)
                        .glassCard(cornerRadius: 16)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func loadContent(reset: Bool) async {
        guard !AppExperienceModesStore.isOffline else { return }
        guard let scope = activeScope else { return }
        if !reset && isLoading { return }
        loadGeneration &+= 1
        let gen = loadGeneration
        let requestedTab = effectiveTab
        if reset {
            if requestedTab == .topLists {
                topListGroups = []
            } else {
                recommendSheets = []
                recommendPage = 1
                recommendIsEnd = true
            }
        }
        isLoading = true
        errorMessage = nil
        defer {
            if loadGeneration == gen {
                isLoading = false
            }
        }

        if requestedTab == .topLists {
            let candidates = scope.providers.filter { $0.capabilities.contains(.topList) }
            var lastErr: Error?
            var mergedGroups: [TopListGroup] = []
            var seenListIds = Set<String>()
            for provider in candidates {
                do {
                    let groups = try await provider.fetchTopLists()
                    for g in groups {
                        let uniqueLists = g.lists.filter { seenListIds.insert($0.id).inserted }
                        if !uniqueLists.isEmpty {
                            mergedGroups.append(TopListGroup(id: g.id, title: g.title, lists: uniqueLists))
                        }
                    }
                } catch is CancellationError {
                    return
                } catch {
                    lastErr = error
                }
            }
            guard !Task.isCancelled, loadGeneration == gen else { return }
            topListGroups = mergedGroups
            if mergedGroups.isEmpty, let lastErr {
                errorMessage = LogRedactor.redact(lastErr.localizedDescription)
            }
        } else {
            let candidates = scope.providers.filter { $0.capabilities.contains(.recommendSheets) }
            let targetPage = reset ? 1 : recommendPage + 1
            var fetchedSheets: [RemotePlaylist] = []
            var anyHasMore = false
            var lastErr: Error?
            for provider in candidates {
                do {
                    let pageRes = try await provider.fetchRecommendSheets(tag: nil, page: targetPage)
                    fetchedSheets.append(contentsOf: pageRes.playlists)
                    if !pageRes.isEnd && !pageRes.playlists.isEmpty {
                        anyHasMore = true
                    }
                } catch is CancellationError {
                    return
                } catch {
                    lastErr = error
                }
            }
            guard !Task.isCancelled, loadGeneration == gen else { return }
            recommendPage = targetPage
            var seen = Set(reset ? [] : recommendSheets.map(\.id))
            var nextList = reset ? [] : recommendSheets
            for item in fetchedSheets where seen.insert(item.id).inserted {
                nextList.append(item)
            }
            recommendSheets = nextList
            recommendIsEnd = !anyHasMore || fetchedSheets.isEmpty
            if nextList.isEmpty, let lastErr {
                errorMessage = LogRedactor.redact(lastErr.localizedDescription)
            }
        }
    }
}

// MARK: - 2.5D Music Universe Canvas

private struct UniverseCoverItem: Identifiable {
    enum Payload {
        case track(Track)
        case playlist(RemotePlaylist)
    }

    let id: String
    let title: String
    let subtitle: String
    let artworkURL: URL?
    let seed: String
    let isPuzzle: Bool
    let isPlaying: Bool
    let payload: Payload
}

private struct UniverseNodeLayout {
    let x: CGFloat
    let y: CGFloat
    let parallax: CGFloat
}

private enum MusicUniverseLayout {
    /// Generates a centered spiral jittered grid around (0, 0) so the viewport center
    /// is always rich and balanced while panning smoothly in any direction.
    static func positions(count: Int, seed: UInt64) -> [UniverseNodeLayout] {
        guard count > 0 else { return [] }
        let cellW: CGFloat = 136
        let cellH: CGFloat = 148
        var coords: [(Int, Int)] = [(0, 0)]
        var step = 1
        var cx = 0
        var cy = 0
        while coords.count < count {
            for _ in 0..<step where coords.count < count { cx += 1; coords.append((cx, cy)) }
            for _ in 0..<step where coords.count < count { cy += 1; coords.append((cx, cy)) }
            step += 1
            for _ in 0..<step where coords.count < count { cx -= 1; coords.append((cx, cy)) }
            for _ in 0..<step where coords.count < count { cy -= 1; coords.append((cx, cy)) }
            step += 1
        }

        return coords.enumerated().map { idx, grid in
            let h1 = splitMix64(seed &+ UInt64(idx) &* 0x9E3779B97F4A7C15)
            let h2 = splitMix64(h1 ^ 0xBF58476D1CE4E5B9)
            let h3 = splitMix64(h2 ^ 0x94D049BB133111EB)
            let jx = (CGFloat(h1 % 1000) / 1000.0 - 0.5) * 40.0
            let jy = (CGFloat(h2 % 1000) / 1000.0 - 0.5) * 44.0
            let parallax: CGFloat = idx == 0 ? 1.04 : (0.90 + CGFloat(h3 % 1000) / 1000.0 * 0.22)
            // Keep center card gently anchored near origin
            let scaleJitter: CGFloat = idx == 0 ? 0.25 : 1.0
            let staggerY: CGFloat = (grid.0 % 2 != 0) ? 26.0 : 0.0
            return UniverseNodeLayout(
                x: CGFloat(grid.0) * cellW + jx * scaleJitter,
                y: CGFloat(grid.1) * cellH + staggerY + jy * scaleJitter,
                parallax: parallax
            )
        }
    }

    private static func splitMix64(_ x: UInt64) -> UInt64 {
        var z = x &+ 0x9E3779B97F4A7C15
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}

private struct MusicUniverseCanvasView: View {
    let items: [UniverseCoverItem]
    let shuffleSeed: UInt64
    @Binding var panOffset: CGSize
    let onSelect: (UniverseCoverItem) -> Void

    @State private var dragStartOffset: CGSize?

    var body: some View {
        let layouts = MusicUniverseLayout.positions(count: items.count, seed: shuffleSeed)
        let maxPanX = max(180, (layouts.map { abs($0.x) }.max() ?? 200) - 60)
        let maxPanY = max(220, (layouts.map { abs($0.y) }.max() ?? 240) - 80)

        GeometryReader { geo in
            let centerX = geo.size.width * 0.5
            let centerY = geo.size.height * 0.46
            let halfW = geo.size.width * 0.5
            let halfH = geo.size.height * 0.5
            let focusRadius = max(min(geo.size.width, geo.size.height) * 0.68, 1)

            ZStack {
                Color.clear
                    .contentShape(Rectangle())

                ForEach(Array(items.enumerated()), id: \.element.id) { idx, item in
                    let node = layouts[idx]
                    let dx = (node.x + panOffset.width) * node.parallax
                    let dy = (node.y + panOffset.height) * node.parallax

                    if abs(dx) <= halfW + 150 && abs(dy) <= halfH + 170 {
                        let dist = hypot(dx, dy) / focusRadius
                        let focus = max(0.0, 1.0 - min(dist, 1.35) / 1.35)
                        let cardScale = 0.64 + 0.50 * pow(focus, 1.25)
                        let cardOpacity = 0.34 + 0.66 * pow(focus, 0.92)
                        let cardZ = Double(focus * 100.0) + (item.isPlaying ? 60.0 : 0.0)

                        UniverseCoverCard(
                            item: item,
                            focus: focus,
                            onTap: { onSelect(item) }
                        )
                        .scaleEffect(cardScale)
                        .opacity(cardOpacity)
                        .position(x: centerX + dx, y: centerY + dy)
                        .zIndex(cardZ)
                    }
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
            .highPriorityGesture(
                DragGesture(minimumDistance: 5)
                    .onChanged { value in
                        if dragStartOffset == nil {
                            dragStartOffset = panOffset
                        }
                        let start = dragStartOffset ?? .zero
                        let rawX = start.width + value.translation.width
                        let rawY = start.height + value.translation.height
                        panOffset = CGSize(
                            width: rubberBand(rawX, limit: maxPanX),
                            height: rubberBand(rawY, limit: maxPanY)
                        )
                    }
                    .onEnded { value in
                        let start = dragStartOffset ?? panOffset
                        dragStartOffset = nil
                        let momentumX = (value.predictedEndTranslation.width - value.translation.width) * 0.42
                        let momentumY = (value.predictedEndTranslation.height - value.translation.height) * 0.42
                        let clampedX = min(maxPanX, max(-maxPanX, start.width + value.translation.width + momentumX))
                        let clampedY = min(maxPanY, max(-maxPanY, start.height + value.translation.height + momentumY))
                        withAnimation(.spring(response: 0.62, dampingFraction: 0.86)) {
                            panOffset = CGSize(width: clampedX, height: clampedY)
                        }
                    }
            )
        }
    }

    private func rubberBand(_ value: CGFloat, limit: CGFloat) -> CGFloat {
        if value > limit {
            return limit + (value - limit) * 0.25
        } else if value < -limit {
            return -limit + (value + limit) * 0.25
        }
        return value
    }
}

private struct UniverseCoverCard: View {
    let item: UniverseCoverItem
    let focus: CGFloat
    let onTap: () -> Void

    private let baseSize: CGFloat = 124

    var body: some View {
        Button(action: onTap) {
            ZStack(alignment: .bottomLeading) {
                ArtworkView(
                    url: item.artworkURL,
                    seed: item.seed,
                    cornerRadius: 0,
                    icon: "music.note",
                    iconSize: 28,
                    ambientShadow: false
                )
                .frame(width: baseSize, height: baseSize)

                LinearGradient(
                    colors: [
                        Color.clear,
                        Color.black.opacity(0.18),
                        Color.black.opacity(0.72)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 60)

                VStack(alignment: .leading, spacing: 1.5) {
                    Text(item.title)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Color.white)
                        .lineLimit(1)
                    Text(item.subtitle)
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.78))
                        .lineLimit(1)
                }
                .padding(.horizontal, item.isPuzzle ? 18 : 9)
                .padding(.bottom, item.isPuzzle ? 14 : 8)

                if item.isPlaying {
                    VStack {
                        HStack {
                            Spacer()
                            Image(systemName: "waveform")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(Color.white)
                                .symbolEffect(.variableColor.iterative)
                                .padding(6)
                                .background(AppTheme.accentPrimary.opacity(0.88), in: Circle())
                                .padding(item.isPuzzle ? 14 : 7)
                        }
                        Spacer()
                    }
                }
            }
            .frame(width: baseSize, height: baseSize)
            .modifier(UniverseCardShapeModifier(isPuzzle: item.isPuzzle, isPlaying: item.isPlaying))
            .shadow(
                color: Color.black.opacity(0.12 + Double(focus) * 0.16),
                radius: 6 + focus * 14,
                y: 4 + focus * 6
            )
        }
        .buttonStyle(TactileScaleButtonStyle(pressedScale: 0.94))
    }
}

private struct UniverseCardShapeModifier: ViewModifier {
    let isPuzzle: Bool
    let isPlaying: Bool

    func body(content: Content) -> some View {
        if isPuzzle {
            content
                .clipShape(PuzzlePieceShape())
                .overlay(
                    PuzzlePieceShape()
                        .stroke(
                            isPlaying ? AppTheme.accentPrimary : Color.white.opacity(0.35),
                            lineWidth: isPlaying ? 1.8 : 0.8
                        )
                )
        } else {
            content
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(
                            isPlaying ? AppTheme.accentPrimary : Color.white.opacity(0.28),
                            lineWidth: isPlaying ? 1.8 : 0.7
                        )
                )
        }
    }
}

/// Classic rounded jigsaw silhouette for visual variety in the 2.5D Music Universe.
private struct PuzzlePieceShape: Shape {
    func path(in rect: CGRect) -> Path {
        let inset = min(rect.width, rect.height) * 0.13
        let r = rect.insetBy(dx: inset, dy: inset)
        let w = r.width
        let h = r.height
        let tab = inset * 0.92
        let neck = w * 0.13
        let corner: CGFloat = 10

        var p = Path()
        p.move(to: CGPoint(x: r.minX + corner, y: r.minY))

        // Top edge with outward knob
        p.addLine(to: CGPoint(x: r.midX - neck, y: r.minY))
        p.addCurve(
            to: CGPoint(x: r.midX + neck, y: r.minY),
            control1: CGPoint(x: r.midX - neck * 1.4, y: r.minY - tab * 1.35),
            control2: CGPoint(x: r.midX + neck * 1.4, y: r.minY - tab * 1.35)
        )
        p.addLine(to: CGPoint(x: r.maxX - corner, y: r.minY))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY + corner), control: CGPoint(x: r.maxX, y: r.minY))

        // Right edge with outward knob
        p.addLine(to: CGPoint(x: r.maxX, y: r.midY - neck))
        p.addCurve(
            to: CGPoint(x: r.maxX, y: r.midY + neck),
            control1: CGPoint(x: r.maxX + tab * 1.35, y: r.midY - neck * 1.4),
            control2: CGPoint(x: r.maxX + tab * 1.35, y: r.midY + neck * 1.4)
        )
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - corner))
        p.addQuadCurve(to: CGPoint(x: r.maxX - corner, y: r.maxY), control: CGPoint(x: r.maxX, y: r.maxY))

        // Bottom edge with inward notch
        p.addLine(to: CGPoint(x: r.midX + neck, y: r.maxY))
        p.addCurve(
            to: CGPoint(x: r.midX - neck, y: r.maxY),
            control1: CGPoint(x: r.midX + neck * 1.3, y: r.maxY - tab * 1.15),
            control2: CGPoint(x: r.midX - neck * 1.3, y: r.maxY - tab * 1.15)
        )
        p.addLine(to: CGPoint(x: r.minX + corner, y: r.maxY))
        p.addQuadCurve(to: CGPoint(x: r.minX, y: r.maxY - corner), control: CGPoint(x: r.minX, y: r.maxY))

        // Left edge with inward notch
        p.addLine(to: CGPoint(x: r.minX, y: r.midY + neck))
        p.addCurve(
            to: CGPoint(x: r.minX, y: r.midY - neck),
            control1: CGPoint(x: r.minX + tab * 1.15, y: r.midY + neck * 1.3),
            control2: CGPoint(x: r.minX + tab * 1.15, y: r.midY - neck * 1.3)
        )
        p.addLine(to: CGPoint(x: r.minX, y: r.minY + corner))
        p.addQuadCurve(to: CGPoint(x: r.minX + corner, y: r.minY), control: CGPoint(x: r.minX, y: r.minY))

        let _ = h
        p.closeSubpath()
        return p
    }
}


// MARK: - 2D Mood Compass Components

private enum MoodCompassEngine {
    static func label(for point: CGPoint) -> String {
        let energy = point.x >= 0 ? "律动" : "舒缓"
        let light = point.y <= 0 ? "明朗" : "深夜"
        if hypot(point.x, point.y) < 0.22 {
            return "平衡漫游 · 随心"
        }
        return "\(light) · \(energy)"
    }

    static func tint(for point: CGPoint) -> Color {
        if point.y <= 0 && point.x >= 0 {
            return AppTheme.accentSecondary
        } else if point.y <= 0 && point.x < 0 {
            return AppTheme.accentMint
        } else if point.y > 0 && point.x < 0 {
            return AppTheme.accentLavender
        } else {
            return AppTheme.accentRose
        }
    }

    /// Deterministic mood coordinate per track in [-0.92, 0.92]^2 based on metadata.
    static func trackCoordinate(for track: Track) -> CGPoint {
        var hash: UInt64 = 14695981039346656037
        for byte in "\(track.title)|\(track.artist)|\(track.id)".utf8 {
            hash ^= UInt64(byte)
            hash &*= 1099511628211
        }
        let h2 = hash ^ (hash >> 29)
        var x = (Double(hash % 1000) / 1000.0) * 1.9 - 0.95
        var y = (Double(h2 % 1000) / 1000.0) * 1.9 - 0.95

        let text = "\(track.title) \(track.album ?? "")".lowercased()
        if text.contains("夜") || text.contains("晚") || text.contains("眠") || text.contains("雨") || text.contains("moon") || text.contains("night") {
            y = abs(y) * 0.7 + 0.22
        } else if text.contains("晴") || text.contains("夏") || text.contains("光") || text.contains("sun") || text.contains("day") {
            y = -abs(y) * 0.7 - 0.22
        }
        if text.contains("dj") || text.contains("remix") || text.contains("live") || text.contains("舞") || text.contains("rock") {
            x = abs(x) * 0.7 + 0.22
        } else if text.contains("piano") || text.contains("钢琴") || text.contains("轻") || text.contains("慢") || text.contains("民谣") {
            x = -abs(x) * 0.7 - 0.22
        }
        return CGPoint(x: max(-0.92, min(0.92, x)), y: max(-0.92, min(0.92, y)))
    }

    static func rankedTracks(from tracks: [Track], around target: CGPoint) -> [Track] {
        tracks.sorted { lhs, rhs in
            let a = trackCoordinate(for: lhs)
            let b = trackCoordinate(for: rhs)
            let da = hypot(a.x - target.x, a.y - target.y)
            let db = hypot(b.x - target.x, b.y - target.y)
            return da < db
        }
    }
}

private struct MoodCompassRadarView: View {
    @Binding var coordinate: CGPoint
    let tracks: [Track]
    let currentTrack: Track?
    let moodTint: Color
    let onSelectTrack: (Track) -> Void

    @State private var lastQuadrant: Int = -1

    var body: some View {
        GeometryReader { geo in
            let diameter = min(geo.size.width - 52, geo.size.height - 44, 336)
            let radius = max(diameter * 0.5, 80)
            let center = CGPoint(x: geo.size.width * 0.5, y: geo.size.height * 0.5)
            let puckPos = CGPoint(
                x: center.x + coordinate.x * (radius - 26),
                y: center.y + coordinate.y * (radius - 26)
            )
            let bubbleAnchors: [CGPoint] = tracks.enumerated().map { idx, _ in
                let angle = (Double(idx) / Double(max(tracks.count, 1))) * (2 * .pi) - .pi * 0.68
                let ringFactor: CGFloat = idx.isMultiple(of: 2) ? 0.66 : 0.44
                return CGPoint(
                    x: center.x + cos(angle) * radius * ringFactor,
                    y: center.y + sin(angle) * radius * ringFactor
                )
            }

            ZStack {
                Circle()
                    .fill(.ultraThinMaterial)
                    .overlay(Circle().fill(moodTint.opacity(0.06)))
                    .overlay(Circle().strokeBorder(AppTheme.borderHairline, lineWidth: 1))
                    .frame(width: diameter, height: diameter)
                    .shadow(color: AppTheme.softShadow, radius: 22, y: 10)
                    .position(center)

                ForEach([0.36, 0.68], id: \.self) { factor in
                    Circle()
                        .strokeBorder(AppTheme.borderHairline.opacity(0.7), lineWidth: 0.7)
                        .frame(width: diameter * factor, height: diameter * factor)
                        .position(center)
                }

                Path { path in
                    path.move(to: CGPoint(x: center.x - radius + 16, y: center.y))
                    path.addLine(to: CGPoint(x: center.x + radius - 16, y: center.y))
                    path.move(to: CGPoint(x: center.x, y: center.y - radius + 16))
                    path.addLine(to: CGPoint(x: center.x, y: center.y + radius - 16))
                }
                .stroke(AppTheme.borderHairline.opacity(0.65), style: StrokeStyle(lineWidth: 0.8, dash: [4, 4]))

                Text("明朗")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(coordinate.y < -0.15 ? moodTint : AppTheme.textSecondary)
                    .position(x: center.x, y: center.y - radius - 16)
                Text("深夜")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(coordinate.y > 0.15 ? moodTint : AppTheme.textSecondary)
                    .position(x: center.x, y: center.y + radius + 16)
                Text("舒缓")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(coordinate.x < -0.15 ? moodTint : AppTheme.textSecondary)
                    .position(x: center.x - radius - 18, y: center.y)
                Text("律动")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(coordinate.x > 0.15 ? moodTint : AppTheme.textSecondary)
                    .position(x: center.x + radius + 18, y: center.y)

                Path { path in
                    for anchor in bubbleAnchors {
                        path.move(to: puckPos)
                        path.addLine(to: anchor)
                    }
                }
                .stroke(
                    LinearGradient(
                        colors: [moodTint.opacity(0.55), Color.white.opacity(0.28)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1.1
                )
                .allowsHitTesting(false)

                ForEach(Array(tracks.enumerated()), id: \.offset) { idx, track in
                    let pos = bubbleAnchors[idx]
                    let isPlaying = currentTrack?.id == track.id && currentTrack?.sourceId == track.sourceId
                    Button {
                        onSelectTrack(track)
                    } label: {
                        VStack(spacing: 4) {
                            ZStack {
                                ArtworkView(
                                    url: track.artworkURL,
                                    seed: "\(track.title)-\(track.artist)",
                                    cornerRadius: 22,
                                    iconSize: 16
                                )
                                .frame(width: isPlaying ? 48 : 42, height: isPlaying ? 48 : 42)
                                .clipShape(Circle())
                                .overlay(
                                    Circle().strokeBorder(
                                        isPlaying ? moodTint : Color.white.opacity(0.85),
                                        lineWidth: isPlaying ? 2.2 : 1.4
                                    )
                                )
                                .shadow(color: moodTint.opacity(isPlaying ? 0.42 : 0.18), radius: 10, y: 4)

                                if isPlaying {
                                    Image(systemName: "waveform")
                                        .font(.system(size: 10, weight: .bold))
                                        .foregroundStyle(Color.white)
                                        .symbolEffect(.variableColor.iterative)
                                        .padding(4)
                                        .background(moodTint.opacity(0.88), in: Circle())
                                }
                            }

                            Text(track.title)
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(AppTheme.textPrimary)
                                .lineLimit(1)
                                .frame(maxWidth: 74)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(AppTheme.surfacePill.opacity(0.85), in: Capsule())
                        }
                    }
                    .buttonStyle(TactileScaleButtonStyle(pressedScale: 0.92))
                    .position(pos)
                    .animation(.spring(response: 0.45, dampingFraction: 0.82), value: track.id)
                }

                ZStack {
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [Color.white.opacity(0.95), moodTint.opacity(0.45), AppTheme.accentLavender.opacity(0.25)],
                                center: .topLeading,
                                startRadius: 4,
                                endRadius: 34
                            )
                        )
                        .frame(width: 52, height: 52)
                        .overlay(Circle().strokeBorder(Color.white.opacity(0.9), lineWidth: 1.4))
                        .shadow(color: moodTint.opacity(0.45), radius: 18, y: 4)

                    Circle()
                        .fill(Color.white.opacity(0.75))
                        .frame(width: 14, height: 14)
                        .blur(radius: 2)
                        .offset(x: -9, y: -9)
                }
                .position(puckPos)
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            let dx = value.location.x - center.x
                            let dy = value.location.y - center.y
                            let maxR = max(radius - 26, 1)
                            let dist = hypot(dx, dy)
                            let clampedDist = min(dist, maxR)
                            let angle = atan2(dy, dx)
                            let nx = (cos(angle) * clampedDist) / maxR
                            let ny = (sin(angle) * clampedDist) / maxR
                            coordinate = CGPoint(x: nx, y: ny)
                            let q = (nx >= 0 ? 1 : 0) + (ny >= 0 ? 2 : 0)
                            if q != lastQuadrant {
                                lastQuadrant = q
                                UISelectionFeedbackGenerator().selectionChanged()
                            }
                        }
                )
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }
}

struct TopListDetailView: View {
    @Environment(AppEnvironment.self) private var env
    let topList: TopListSummary

    @State private var tracks: [Track] = []
    @State private var page = 1
    @State private var isEnd = true
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var savedBanner = false
    @State private var loadGeneration: UInt64 = 0

    var body: some View {
        ZStack {
            PastelMeshBackground(artworkURL: topList.artworkURL, artworkOpacity: 0.22)
            List {
                Section {
                    HStack(spacing: 14) {
                        ArtworkView(
                            url: topList.artworkURL,
                            seed: topList.title,
                            cornerRadius: 16,
                            icon: "chart.bar.fill",
                            iconSize: 28,
                            ambientShadow: true
                        )
                        .frame(width: 72, height: 72)

                        VStack(alignment: .leading, spacing: 6) {
                            Text(topList.title)
                                .font(.headline)
                                .foregroundStyle(AppTheme.textPrimary)
                            if let desc = topList.description, !desc.isEmpty {
                                Text(desc)
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.textSecondary)
                                    .lineLimit(2)
                            }
                            if !tracks.isEmpty {
                                HStack(spacing: 10) {
                                    Button {
                                        env.playerService.play(tracks: tracks, startIndex: 0)
                                    } label: {
                                        Label("播放全部", systemImage: "play.fill")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(AppTheme.accentInkForeground)
                                            .padding(.horizontal, 14)
                                            .padding(.vertical, 7)
                                            .background(AppTheme.accentInk, in: Capsule())
                                    }
                                    .buttonStyle(.plain)

                                    Button {
                                        guard env.libraryStore.importPlaylist(name: topList.title, tracks: tracks) != nil else { return }
                                        savedBanner = true
                                    } label: {
                                        Label(savedBanner ? "已收藏歌单" : "存为歌单", systemImage: savedBanner ? "checkmark" : "square.and.arrow.down")
                                            .font(.caption.weight(.medium))
                                            .foregroundStyle(AppTheme.textPrimary)
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 7)
                                            .background(AppTheme.surfaceSubtle, in: Capsule())
                                    }
                                    .buttonStyle(.plain)

                                    if tracks.contains(where: { $0.sourceKind != .local }) {
                                        Button {
                                            for t in tracks where t.sourceKind != .local {
                                                env.downloadManager.enqueue(track: t, preferredQuality: env.playerService.preferredQuality)
                                            }
                                        } label: {
                                            Image(systemName: "arrow.down.circle")
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(AppTheme.accentPrimary)
                                                .frame(width: 30, height: 30)
                                                .background(AppTheme.surfaceSubtle, in: Circle())
                                        }
                                        .buttonStyle(.plain)
                                        .accessibilityLabel("批量下载榜单")
                                    }
                                }
                            }
                        }
                    }
                    .padding(.vertical, 4)
                    .listRowBackground(AppTheme.surfaceRow)
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .font(.footnote)
                            .foregroundStyle(AppTheme.accentRose)
                    }
                    .listRowBackground(AppTheme.surfaceRow)
                }

                Section("榜单曲目（\(tracks.count)）") {
                    if isLoading && tracks.isEmpty {
                        HStack {
                            Spacer()
                            ProgressView()
                            Spacer()
                        }
                        .listRowBackground(AppTheme.surfaceRow)
                    } else {
                        ForEach(Array(tracks.enumerated()), id: \.offset) { idx, track in
                            Button {
                                env.playerService.play(tracks: tracks, startIndex: idx)
                            } label: {
                                HStack(spacing: 10) {
                                    Text("\(idx + 1)")
                                        .font(.caption.bold().monospacedDigit())
                                        .foregroundStyle(idx < 3 ? AppTheme.accentPrimary : AppTheme.textTertiary)
                                        .frame(width: 22)
                                    TrackRowContent(
                                        track: track,
                                        isPlaying: env.playerService.currentTrack?.id == track.id
                                            && env.playerService.currentTrack?.sourceId == track.sourceId,
                                        isDownloaded: env.downloadManager.isDownloaded(track)
                                    )
                                }
                            }
                            .buttonStyle(.plain)
                            .listRowBackground(AppTheme.surfaceRow)
                            .swipeActions(edge: .leading, allowsFullSwipe: true) {
                                Button {
                                    env.playerService.enqueueNext(track)
                                } label: {
                                    Label("下一首", systemImage: "text.insert")
                                }
                                .tint(AppTheme.accentPrimary)
                            }
                            .contextMenu {
                                Button {
                                    env.playerService.enqueueNext(track)
                                } label: {
                                    Label("下一首播放", systemImage: "text.insert")
                                }
                                if track.sourceKind != .local {
                                    Button {
                                        env.downloadManager.enqueue(track: track, preferredQuality: env.playerService.preferredQuality)
                                    } label: {
                                        Label("离线下载", systemImage: "arrow.down.circle")
                                    }
                                }
                            }
                        }

                        if !isEnd {
                            Button {
                                Task { await loadPage(reset: false) }
                            } label: {
                                HStack {
                                    Spacer()
                                    if isLoading {
                                        ProgressView()
                                    } else {
                                        Text("加载更多")
                                            .foregroundStyle(AppTheme.accentPrimary)
                                    }
                                    Spacer()
                                }
                            }
                            .listRowBackground(AppTheme.surfaceRow)
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .contentMargins(.bottom, env.playerService.currentTrack == nil ? 24 : 92, for: .scrollContent)
        }
        .libraryWriteFeedback(env.libraryStore)
        .navigationTitle(topList.title)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            if tracks.isEmpty {
                await loadPage(reset: true)
            }
        }
    }

    private func loadPage(reset: Bool) async {
        guard let provider = env.pluginManager.catalogProvider(forPluginId: topList.sourceId) else {
            errorMessage = "对应插件未启用或已卸载"
            return
        }
        if !reset && isLoading { return }
        loadGeneration &+= 1
        let gen = loadGeneration
        isLoading = true
        errorMessage = nil
        defer {
            if loadGeneration == gen {
                isLoading = false
            }
        }
        let targetPage = reset ? 1 : page + 1
        do {
            let res = try await provider.fetchTopListDetail(list: topList, page: targetPage)
            guard !Task.isCancelled, loadGeneration == gen else { return }
            page = targetPage
            if reset {
                tracks = res.tracks
            } else {
                var seen = Set(tracks.map { "\($0.sourceId)::\($0.id)" })
                for t in res.tracks where seen.insert("\(t.sourceId)::\(t.id)").inserted {
                    tracks.append(t)
                }
            }
            isEnd = res.isEnd || res.tracks.isEmpty
        } catch is CancellationError {
            return
        } catch {
            guard loadGeneration == gen else { return }
            errorMessage = LogRedactor.redact(error.localizedDescription)
        }
    }
}

struct SmartPlaylistsSection: View {
    @Environment(AppEnvironment.self) private var env
    @State private var smartPlaylists: [SmartPlaylist] = []

    var body: some View {
        let nonEmpty = smartPlaylists.filter { !$0.tracks.isEmpty }
        Group {
            if !nonEmpty.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    GlassSectionHeader(title: "智能歌单", subtitle: "自动根据听歌习惯与本地无损曲库聚合")
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 12) {
                            ForEach(nonEmpty) { smart in
                                NavigationLink {
                                    SmartPlaylistDetailView(kind: smart.kind)
                                } label: {
                                    VStack(alignment: .leading, spacing: 8) {
                                        HStack {
                                            Image(systemName: smart.kind.systemImage)
                                                .font(.subheadline.weight(.semibold))
                                                .foregroundStyle(tintFor(smart.kind))
                                                .frame(width: 32, height: 32)
                                                .background(AppTheme.surfaceSubtle, in: Circle())
                                            Spacer()
                                            Text("\(smart.tracks.count) 首")
                                                .font(.caption2.monospacedDigit().weight(.semibold))
                                                .foregroundStyle(AppTheme.textSecondary)
                                        }
                                        Text(smart.kind.title)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(AppTheme.textPrimary)
                                            .lineLimit(1)
                                        Text(smart.kind.subtitle)
                                            .font(.caption2)
                                            .foregroundStyle(AppTheme.textSecondary)
                                            .lineLimit(1)
                                    }
                                    .frame(width: 154, alignment: .leading)
                                    .padding(13)
                                    .glassCard(cornerRadius: 20, tint: tintFor(smart.kind))
                                }
                                .buttonStyle(TactileScaleButtonStyle())
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
        }
        .task(id: refreshFingerprint) {
            recompute()
        }
    }

    private var refreshFingerprint: String {
        "\(env.libraryStore.historyRevision)-\(env.libraryStore.favorites.count)-\(env.downloadManager.downloadedRecords.count)-\(env.localLibraryManager.allTracks.count)"
    }

    private func recompute() {
        smartPlaylists = env.libraryStore.computeSmartPlaylists(
            localTracks: env.localLibraryManager.allTracks,
            downloadedRecords: env.downloadManager.downloadedRecords
        )
    }

    private func tintFor(_ kind: SmartPlaylistKind) -> Color {
        switch kind {
        case .frequentNotFavorited: return AppTheme.accentPrimary
        case .recentSevenDays: return AppTheme.accentMint
        case .recentThirtyDays: return AppTheme.accentSecondary
        case .favoritedNeverPlayed: return AppTheme.accentRose
        case .longAudio: return AppTheme.accentLavender
        case .localLossless: return AppTheme.accentLavender
        case .topPlayed: return AppTheme.accentRose
        }
    }
}

struct SmartPlaylistDetailView: View {
    @Environment(AppEnvironment.self) private var env
    let kind: SmartPlaylistKind

    @State private var tracks: [Track] = []

    var body: some View {
        ZStack {
            PastelMeshBackground(artworkURL: tracks.first?.artworkURL, artworkOpacity: 0.22)
            List {
                if !tracks.isEmpty {
                    Section {
                        Button {
                            env.playerService.play(tracks: tracks, startIndex: 0)
                        } label: {
                            HStack {
                                Image(systemName: "play.fill")
                                Text("播放全部（\(tracks.count) 首）")
                                    .font(.subheadline.weight(.semibold))
                            }
                            .foregroundStyle(AppTheme.accentInkForeground)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(AppTheme.accentInk, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                    }
                }

                if tracks.isEmpty {
                    ContentUnavailableView(
                        "暂无符合条件的歌曲",
                        systemImage: kind.systemImage,
                        description: Text(kind.subtitle)
                    )
                    .listRowBackground(Color.clear)
                } else {
                    Section {
                        ForEach(tracks, id: \.self) { track in
                            Button {
                                if let idx = tracks.firstIndex(where: { $0.sourceId == track.sourceId && $0.id == track.id }) {
                                    env.playerService.play(tracks: tracks, startIndex: idx)
                                }
                            } label: {
                                TrackRowContent(
                                    track: track,
                                    isPlaying: env.playerService.currentTrack?.id == track.id
                                        && env.playerService.currentTrack?.sourceId == track.sourceId,
                                    isDownloaded: env.downloadManager.isDownloaded(track)
                                )
                            }
                            .buttonStyle(.plain)
                            .listRowBackground(AppTheme.surfaceRow)
                            .swipeActions(edge: .leading, allowsFullSwipe: true) {
                                Button {
                                    env.playerService.enqueueNext(track)
                                } label: {
                                    Label("下一首", systemImage: "text.insert")
                                }
                                .tint(AppTheme.accentPrimary)
                            }
                            .contextMenu {
                                Button {
                                    env.playerService.enqueueNext(track)
                                } label: {
                                    Label("下一首播放", systemImage: "text.insert")
                                }
                                if track.sourceKind != .local {
                                    Button {
                                        env.downloadManager.enqueue(track: track, preferredQuality: env.playerService.preferredQuality)
                                    } label: {
                                        Label("离线下载", systemImage: "arrow.down.circle")
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .contentMargins(.bottom, env.playerService.currentTrack == nil ? 24 : 92, for: .scrollContent)
        }
        .navigationTitle(kind.title)
        .navigationBarTitleDisplayMode(.large)
        .task {
            let all = env.libraryStore.computeSmartPlaylists(
                localTracks: env.localLibraryManager.allTracks,
                downloadedRecords: env.downloadManager.downloadedRecords
            )
            tracks = all.first(where: { $0.kind == kind })?.tracks ?? []
        }
    }
}
