import MusicCore
import SwiftUI
import UIKit

enum CreativeVisualTab: String, CaseIterable, Identifiable {
    case moodCompass
    case vinylCrate
    case musicUniverse
    case soundFilmstrip

    var id: String { rawValue }

    var title: String {
        switch self {
        case .moodCompass: return "情绪罗盘"
        case .vinylCrate: return "黑胶箱"
        case .musicUniverse: return "音乐星图"
        case .soundFilmstrip: return "声波胶片"
        }
    }

    var systemImage: String {
        switch self {
        case .moodCompass: return "safari.fill"
        case .vinylCrate: return "opticaldisc.fill"
        case .musicUniverse: return "sparkles"
        case .soundFilmstrip: return "film.stack.fill"
        }
    }
}

/// Unified iOS Liquid Glass Creative Visual Hub porting Android's 4 signature views
/// (Mood Compass, 3D Vinyl Crate, Music Universe Constellation, and Sound Filmstrip Timeline)
/// backed by real acoustic mood/energy clustering via `TrackMoodEnergyAnalyzer`.
struct CreativeVisualHubView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    @State private var selectedTab: CreativeVisualTab
    @State private var profilesByKey: [String: TrackMoodProfile] = [:]
    @State private var isAnalyzingAcoustics = false
    @State private var acousticCount = 0
    @State private var inspectedCrate: VinylCrateEntry?

    init(initialTab: CreativeVisualTab = .moodCompass) {
        _selectedTab = State(initialValue: initialTab)
    }

    private var trackPool: [Track] {
        var seen = Set<String>()
        var result: [Track] = []
        let sources: [[Track]] = [
            env.libraryStore.playHistory,
            env.libraryStore.favorites,
            env.localLibraryManager.allTracks,
            env.playerService.queue
        ]
        for list in sources {
            for track in list {
                let key = TrackMoodEnergyAnalyzer.trackKey(for: track)
                if seen.insert(key).inserted {
                    result.append(track)
                }
            }
        }
        return result
    }

    private var vinylCrates: [VinylCrateEntry] {
        var crates: [VinylCrateEntry] = []

        if !env.libraryStore.favorites.isEmpty {
            let favs = env.libraryStore.favorites
            crates.append(VinylCrateEntry(
                id: "crate:favorites",
                title: "我喜欢的黑胶珍藏",
                subtitle: "\(favs.count) 首精选 · 红心常听",
                badge: "红心珍藏",
                artworkURL: favs.first?.artworkURL,
                tracks: favs,
                gradientStart: Color(red: 0.96, green: 0.36, blue: 0.54),
                gradientEnd: Color(red: 0.58, green: 0.34, blue: 0.92)
            ))
        }

        if !env.libraryStore.playHistory.isEmpty {
            let recent = Array(env.libraryStore.playHistory.prefix(30))
            crates.append(VinylCrateEntry(
                id: "crate:recent",
                title: "近期回响精选集",
                subtitle: "\(recent.count) 首最近播放",
                badge: "听歌印记",
                artworkURL: recent.first?.artworkURL,
                tracks: recent,
                gradientStart: Color(red: 0.25, green: 0.58, blue: 0.98),
                gradientEnd: Color(red: 0.36, green: 0.34, blue: 0.92)
            ))
        }

        let palettePairs: [(Color, Color)] = [
            (Color(red: 0.95, green: 0.62, blue: 0.18), Color(red: 0.90, green: 0.32, blue: 0.44)),
            (Color(red: 0.14, green: 0.74, blue: 0.62), Color(red: 0.20, green: 0.52, blue: 0.92)),
            (Color(red: 0.58, green: 0.42, blue: 0.96), Color(red: 0.88, green: 0.36, blue: 0.74)),
            (Color(red: 0.24, green: 0.32, blue: 0.68), Color(red: 0.48, green: 0.26, blue: 0.64))
        ]

        for (idx, playlist) in env.libraryStore.playlists.prefix(8).enumerated() {
            let tracks = playlist.decodedTracks()
            guard !tracks.isEmpty else { continue }
            let pair = palettePairs[idx % palettePairs.count]
            crates.append(VinylCrateEntry(
                id: "crate:pl:\(playlist.playlistId)",
                title: playlist.name,
                subtitle: "\(tracks.count) 首曲目 · 自建歌单",
                badge: "私人歌单",
                artworkURL: tracks.first?.artworkURL,
                tracks: tracks,
                gradientStart: pair.0,
                gradientEnd: pair.1
            ))
        }

        // Group albums from track pool if crates are few
        if crates.count < 6 {
            let grouped = Dictionary(grouping: trackPool) { track -> String in
                let album = track.album?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                return album.isEmpty ? track.artist : album
            }
            let sortedAlbums = grouped.sorted { $0.value.count > $1.value.count }.prefix(6)
            for (idx, entry) in sortedAlbums.enumerated() {
                let pair = palettePairs[(idx + crates.count) % palettePairs.count]
                let tracks = entry.value
                crates.append(VinylCrateEntry(
                    id: "crate:album:\(entry.key)",
                    title: entry.key,
                    subtitle: "\(tracks.first?.artist ?? "群星") · \(tracks.count) 首",
                    badge: "专辑黑胶",
                    artworkURL: tracks.first?.artworkURL,
                    tracks: tracks,
                    gradientStart: pair.0,
                    gradientEnd: pair.1
                ))
            }
        }
        return crates
    }

    var body: some View {
        NavigationStack {
            ZStack {
                PastelMeshBackground(
                    artworkURL: env.playerService.currentTrack?.artworkURL,
                    artworkOpacity: 0.20
                )

                VStack(spacing: 14) {
                    tabSelectorBar
                        .padding(.horizontal, 16)
                        .padding(.top, 4)

                    ScrollView {
                        Group {
                            switch selectedTab {
                            case .moodCompass:
                                MoodCompassSection(
                                    trackPool: trackPool,
                                    profilesByKey: profilesByKey,
                                    isAnalyzingAcoustics: isAnalyzingAcoustics,
                                    acousticCount: acousticCount,
                                    onTriggerAcousticScan: {
                                        Task { await runAcousticScan() }
                                    },
                                    onPlayTracks: { tracks, index in
                                        env.playerService.play(tracks: tracks, startIndex: index)
                                    }
                                )
                            case .vinylCrate:
                                VinylCrateSection(
                                    items: vinylCrates,
                                    currentTrackKey: env.playerService.currentTrack.map(TrackMoodEnergyAnalyzer.trackKey(for:)),
                                    onPlayItem: { item in
                                        guard !item.tracks.isEmpty else { return }
                                        env.playerService.play(tracks: item.tracks, startIndex: 0)
                                    },
                                    onOpenItem: { item in
                                        inspectedCrate = item
                                    }
                                )
                            case .musicUniverse:
                                MusicUniverseSection(
                                    tracks: trackPool,
                                    profilesByKey: profilesByKey,
                                    onPlayTrack: { tracks, index in
                                        env.playerService.play(tracks: tracks, startIndex: index)
                                    }
                                )
                            case .soundFilmstrip:
                                SoundFilmstripSection(
                                    tracks: env.libraryStore.playHistory.isEmpty ? trackPool : env.libraryStore.playHistory,
                                    historyMeta: env.libraryStore.fetchPlayHistoryMetadata(),
                                    profilesByKey: profilesByKey,
                                    currentTrackKey: env.playerService.currentTrack.map(TrackMoodEnergyAnalyzer.trackKey(for:)),
                                    onPlayTrack: { tracks, index in
                                        env.playerService.play(tracks: tracks, startIndex: index)
                                    }
                                )
                            }
                        }
                        .padding(.bottom, 32)
                    }
                }
            }
            .navigationTitle("创意听觉空间")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .sheet(item: $inspectedCrate) { crate in
                crateDetailSheet(crate)
            }
            .task {
                bootstrapMoodProfiles()
            }
        }
    }

    private var tabSelectorBar: some View {
        HStack(spacing: 6) {
            ForEach(CreativeVisualTab.allCases) { tab in
                let isSelected = selectedTab == tab
                Button {
                    withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) {
                        selectedTab = tab
                    }
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: tab.systemImage)
                            .font(.system(size: 12, weight: .semibold))
                        Text(tab.title)
                            .font(.caption.weight(.bold))
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .foregroundStyle(isSelected ? AppTheme.accentInkForeground : AppTheme.textSecondary)
                    .background {
                        if isSelected {
                            Capsule().fill(AppTheme.accentInk)
                        }
                    }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .glassCard(cornerRadius: 24, liveBlur: true)
    }

    private func crateDetailSheet(_ crate: VinylCrateEntry) -> some View {
        NavigationStack {
            ZStack {
                PastelMeshBackground(artworkURL: crate.artworkURL, artworkOpacity: 0.2)
                List {
                    ForEach(Array(crate.tracks.enumerated()), id: \.offset) { idx, track in
                        Button {
                            env.playerService.play(tracks: crate.tracks, startIndex: idx)
                            inspectedCrate = nil
                        } label: {
                            HStack(spacing: 12) {
                                ArtworkView(url: track.artworkURL, seed: track.id, cornerRadius: 10)
                                    .frame(width: 44, height: 44)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(track.title)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(AppTheme.textPrimary)
                                        .lineLimit(1)
                                    Text(track.artist)
                                        .font(.caption)
                                        .foregroundStyle(AppTheme.textSecondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                                Image(systemName: "play.fill")
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.accentPrimary)
                            }
                        }
                        .listRowBackground(AppTheme.surfaceRow)
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .navigationTitle(crate.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { inspectedCrate = nil }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    // MARK: - Acoustic Mood Profile Loading & Scanning

    private func bootstrapMoodProfiles() {
        let cached = TrackMoodProfileCache.shared.allProfiles()
        let meta = env.libraryStore.fetchPlayHistoryMetadata()
        var merged = cached
        for track in trackPool {
            let key = TrackMoodEnergyAnalyzer.trackKey(for: track)
            if merged[key] == nil {
                merged[key] = TrackMoodEnergyAnalyzer.heuristicProfile(
                    for: track,
                    playCount: meta.playCountByKey[key] ?? 0,
                    lastPlayedAt: meta.lastPlayedByKey[key]
                )
            }
        }
        profilesByKey = merged
        acousticCount = merged.values.filter(\.isAcousticAnalysis).count
    }

    private func runAcousticScan() async {
        guard !isAnalyzingAcoustics else { return }
        isAnalyzingAcoustics = true
        defer { isAnalyzingAcoustics = false }

        let quality = env.playerService.activeQuality ?? env.playerService.preferredQuality
        var newlyAnalyzed: [TrackMoodProfile] = []

        for track in trackPool.prefix(24) {
            let key = TrackMoodEnergyAnalyzer.trackKey(for: track)
            if profilesByKey[key]?.isAcousticAnalysis == true { continue }

            do {
                let profile: TrackMoodProfile?
                if track.sourceKind == .local {
                    profile = try await env.localLibraryManager.withTransientLocalURL(
                        for: track,
                        downloadIfNeeded: false
                    ) { url in
                        try await Task.detached(priority: .utility) {
                            try TrackMoodEnergyAnalyzer.analyzeAudioFile(at: url, trackKey: key)
                        }.value
                    }
                } else if let source = env.downloadManager.localMediaSource(for: track)
                    ?? env.streamCacheManager.completeCachedSource(for: track, quality: quality) {
                    let url = source.url
                    profile = try await Task.detached(priority: .utility) {
                        try TrackMoodEnergyAnalyzer.analyzeAudioFile(at: url, trackKey: key)
                    }.value
                } else {
                    profile = nil
                }

                if let profile {
                    profilesByKey[key] = profile
                    newlyAnalyzed.append(profile)
                    acousticCount = profilesByKey.values.filter(\.isAcousticAnalysis).count
                }
            } catch {
                continue
            }
        }

        if !newlyAnalyzed.isEmpty {
            TrackMoodProfileCache.shared.storeBatch(newlyAnalyzed, persist: true)
        }
    }
}

// MARK: - 1. Mood Compass (情绪罗盘)

private struct MoodCompassSection: View {
    let trackPool: [Track]
    let profilesByKey: [String: TrackMoodProfile]
    let isAnalyzingAcoustics: Bool
    let acousticCount: Int
    let onTriggerAcousticScan: () -> Void
    let onPlayTracks: ([Track], Int) -> Void

    // Normalized compass coordinates in [-1, 1]: x = energy * 2 - 1, y = -valence
    @State private var puckX: Double = 0.28
    @State private var puckY: Double = -0.26
    @State private var lastQuadrant: MoodQuadrant = .energeticRhythm

    private var targetValence: Double { -puckY }
    private var targetEnergy: Double { (puckX + 1.0) / 2.0 }
    private var activeQuadrant: MoodQuadrant {
        TrackMoodEnergyAnalyzer.classify(valence: targetValence, energy: targetEnergy)
    }

    private var quadrantColor: Color {
        moodColor(for: activeQuadrant)
    }

    private var nearestTracks: [Track] {
        TrackMoodEnergyAnalyzer.buildMoodRadioQueue(
            targetValence: targetValence,
            targetEnergy: targetEnergy,
            tracks: trackPool,
            profilesByKey: profilesByKey,
            limit: 18
        )
    }

    private var floatingTracks: [Track] {
        Array(nearestTracks.prefix(6))
    }

    var body: some View {
        VStack(spacing: 14) {
            // Header + random jump & acoustic analysis pills
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Image(systemName: activeQuadrant.systemImage)
                            .foregroundStyle(quadrantColor)
                        Text("当前心境 · \(activeQuadrant.rawValue)")
                            .font(.headline.bold())
                            .foregroundStyle(AppTheme.textPrimary)
                    }
                    Text(activeQuadrant.subtitle)
                        .font(.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                }

                Spacer()

                Button(action: onTriggerAcousticScan) {
                    if isAnalyzingAcoustics {
                        ProgressView()
                            .scaleEffect(0.75)
                            .frame(width: 34, height: 34)
                    } else {
                        Image(systemName: "waveform.path.ecg")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(acousticCount > 0 ? AppTheme.accentMint : AppTheme.textSecondary)
                            .frame(width: 34, height: 34)
                    }
                }
                .background(AppTheme.surfacePill, in: Circle())
                .overlay(Circle().strokeBorder(AppTheme.borderHairline, lineWidth: 0.7))
                .accessibilityLabel("分析本地音频情绪特征")

                Button {
                    let angle = Double.random(in: 0..<(2 * .pi))
                    let dist = Double.random(in: 0.25...0.80)
                    withAnimation(.spring(response: 0.42, dampingFraction: 0.75)) {
                        puckX = max(-0.85, min(0.85, cos(angle) * dist))
                        puckY = max(-0.85, min(0.85, sin(angle) * dist))
                    }
                    lastQuadrant = activeQuadrant
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                } label: {
                    Image(systemName: "die.face.5.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(quadrantColor)
                        .frame(width: 34, height: 34)
                }
                .background(AppTheme.surfacePill, in: Circle())
                .overlay(Circle().strokeBorder(AppTheme.borderHairline, lineWidth: 0.7))
                .accessibilityLabel("随机心境")
            }
            .padding(.horizontal, 18)

            // Interactive 2D Radar Dish
            GeometryReader { geo in
                let diameter = min(geo.size.width, geo.size.height) * 0.94
                let radius = diameter / 2.0
                let center = CGPoint(x: radius, y: radius)
                let puckPos = CGPoint(
                    x: center.x + puckX * radius * 0.78,
                    y: center.y + puckY * radius * 0.78
                )
                let bubblePositions: [CGPoint] = (0..<floatingTracks.count).map { idx in
                    let angle = -.pi / 2.0 + Double(idx) * (2.0 * .pi / Double(max(1, floatingTracks.count))) + 0.25
                    let r = radius * (idx % 2 == 0 ? 0.72 : 0.56)
                    return CGPoint(x: center.x + cos(angle) * r, y: center.y + sin(angle) * r)
                }

                ZStack {
                    // Ambient radial glow, frosted concentric rings, dashed axes, star dots & tether lines
                    Canvas { ctx, size in
                        let c = CGPoint(x: size.width / 2, y: size.height / 2)
                        let rad = min(size.width, size.height) / 2
                        let p = CGPoint(x: c.x + puckX * rad * 0.78, y: c.y + puckY * rad * 0.78)

                        // Ambient quadrant wash
                        let washGradient = Gradient(colors: [quadrantColor.opacity(0.32), .clear])
                        ctx.fill(
                            Path(ellipseIn: CGRect(x: c.x - rad, y: c.y - rad, width: rad * 2, height: rad * 2)),
                            with: .radialGradient(washGradient, center: p, startRadius: 4, endRadius: rad * 0.96)
                        )

                        // Concentric rings
                        for factor in [1.0, 0.72, 0.44] {
                            let r = rad * factor
                            let rect = CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)
                            ctx.stroke(
                                Path(ellipseIn: rect),
                                with: .color(Color.white.opacity(factor == 1.0 ? 0.55 : 0.28)),
                                lineWidth: factor == 1.0 ? 1.4 : 0.9
                            )
                        }

                        // Dashed axes
                        var vAxis = Path()
                        vAxis.move(to: CGPoint(x: c.x, y: 12))
                        vAxis.addLine(to: CGPoint(x: c.x, y: size.height - 12))
                        ctx.stroke(vAxis, with: .color(Color.white.opacity(0.35)), style: StrokeStyle(lineWidth: 1, dash: [6, 6]))

                        var hAxis = Path()
                        hAxis.move(to: CGPoint(x: 12, y: c.y))
                        hAxis.addLine(to: CGPoint(x: size.width - 12, y: c.y))
                        ctx.stroke(hAxis, with: .color(Color.white.opacity(0.35)), style: StrokeStyle(lineWidth: 1, dash: [6, 6]))

                        // Background dots for all profiled tracks
                        for track in trackPool.prefix(60) {
                            let key = TrackMoodEnergyAnalyzer.trackKey(for: track)
                            if let prof = profilesByKey[key] {
                                let dx = c.x + prof.compassX * rad * 0.78
                                let dy = c.y + prof.compassY * rad * 0.78
                                let dotRect = CGRect(x: dx - 2.5, y: dy - 2.5, width: 5, height: 5)
                                ctx.fill(Path(ellipseIn: dotRect), with: .color(moodColor(for: prof.quadrant).opacity(0.45)))
                            }
                        }

                        // Tether lines from puck to floating bubbles
                        for bPos in bubblePositions {
                            var line = Path()
                            line.move(to: p)
                            line.addLine(to: bPos)
                            ctx.stroke(
                                line,
                                with: .linearGradient(
                                    Gradient(colors: [quadrantColor.opacity(0.75), quadrantColor.opacity(0.16)]),
                                    startPoint: p,
                                    endPoint: bPos
                                ),
                                lineWidth: 1.8
                            )
                        }
                    }

                    // Axis Labels
                    axisTag("明朗").position(x: center.x, y: 16)
                    axisTag("深夜").position(x: center.x, y: diameter - 16)
                    axisTag("舒缓").position(x: 28, y: center.y)
                    axisTag("律动").position(x: diameter - 28, y: center.y)

                    // Floating Song Bubbles
                    ForEach(Array(floatingTracks.enumerated()), id: \.offset) { idx, track in
                        let pos = bubblePositions[idx]
                        Button {
                            onPlayTracks(nearestTracks, idx)
                        } label: {
                            VStack(spacing: 3) {
                                ArtworkView(url: track.artworkURL, seed: track.id, cornerRadius: 26)
                                    .frame(width: 52, height: 52)
                                    .clipShape(Circle())
                                    .overlay(Circle().strokeBorder(Color.white.opacity(0.85), lineWidth: 1.5))
                                    .shadow(color: quadrantColor.opacity(0.32), radius: 8, y: 3)

                                Text(track.title)
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(AppTheme.textPrimary)
                                    .lineLimit(1)
                                    .frame(width: 72)
                            }
                        }
                        .buttonStyle(.plain)
                        .position(x: pos.x, y: pos.y)
                    }

                    // Draggable Liquid Glass Puck
                    ZStack {
                        Circle()
                            .fill(.ultraThinMaterial)
                            .overlay(
                                Circle().fill(
                                    RadialGradient(
                                        colors: [quadrantColor.opacity(0.75), .clear],
                                        center: .center,
                                        startRadius: 2,
                                        endRadius: 24
                                    )
                                )
                            )
                            .overlay(Circle().strokeBorder(Color.white.opacity(0.85), lineWidth: 1.2))
                            .shadow(color: quadrantColor.opacity(0.45), radius: 12, y: 4)
                        Circle()
                            .fill(Color.white)
                            .frame(width: 13, height: 13)
                    }
                    .frame(width: 46, height: 46)
                    .position(x: puckPos.x, y: puckPos.y)
                }
                .frame(width: diameter, height: diameter)
                .contentShape(Circle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            let nx = (value.location.x - center.x) / (radius * 0.78)
                            let ny = (value.location.y - center.y) / (radius * 0.78)
                            let mag = hypot(nx, ny)
                            if mag > 0.92 {
                                puckX = nx / mag * 0.92
                                puckY = ny / mag * 0.92
                            } else {
                                puckX = nx
                                puckY = ny
                            }
                            let newQ = activeQuadrant
                            if newQ != lastQuadrant {
                                lastQuadrant = newQ
                                UISelectionFeedbackGenerator().selectionChanged()
                            }
                        }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(height: 350)
            .padding(.horizontal, 12)

            // Quick 4-quadrant selector pills
            HStack(spacing: 8) {
                ForEach(MoodQuadrant.allCases) { q in
                    let active = q == activeQuadrant
                    Button {
                        let anchor = q.anchorCoordinate
                        withAnimation(.spring(response: 0.36, dampingFraction: 0.8)) {
                            puckX = anchor.energy * 2.0 - 1.0
                            puckY = -anchor.valence
                            lastQuadrant = q
                        }
                        UISelectionFeedbackGenerator().selectionChanged()
                    } label: {
                        Text(q.rawValue)
                            .font(.caption2.weight(.bold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .foregroundStyle(active ? .white : AppTheme.textSecondary)
                            .background(active ? moodColor(for: q) : AppTheme.surfacePill, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }

            // Primary "Play This Mood Radio" CTA
            Button {
                guard !nearestTracks.isEmpty else { return }
                onPlayTracks(nearestTracks, 0)
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            } label: {
                Label("按当前情绪开播「\(activeQuadrant.rawValue)」", systemImage: "play.fill")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(AppTheme.accentInkForeground)
                    .padding(.horizontal, 26)
                    .padding(.vertical, 13)
                    .background(AppTheme.accentInk, in: Capsule())
                    .shadow(color: quadrantColor.opacity(0.28), radius: 10, y: 4)
            }
            .buttonStyle(TactileScaleButtonStyle())
            .disabled(nearestTracks.isEmpty)

            if acousticCount > 0 {
                Text("已结合 \(acousticCount) 首本地音频的频谱质心与能量特征")
                    .font(.caption2)
                    .foregroundStyle(AppTheme.textTertiary)
            }
        }
    }

    private func axisTag(_ text: String) -> some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(AppTheme.textSecondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 3)
            .background(AppTheme.surfacePill, in: Capsule())
            .overlay(Capsule().strokeBorder(AppTheme.borderHairline, lineWidth: 0.6))
    }
}

// MARK: - 2. 3D Vinyl Crate (黑胶唱片箱)

private struct VinylCrateEntry: Identifiable {
    let id: String
    let title: String
    let subtitle: String
    let badge: String
    let artworkURL: URL?
    let tracks: [Track]
    let gradientStart: Color
    let gradientEnd: Color
}

private struct VinylCrateSection: View {
    let items: [VinylCrateEntry]
    let currentTrackKey: String?
    let onPlayItem: (VinylCrateEntry) -> Void
    let onOpenItem: (VinylCrateEntry) -> Void

    @State private var activeIndex: Int = 0
    @State private var dragOffsetY: CGFloat = 0

    private var safeIndex: Int {
        guard !items.isEmpty else { return 0 }
        return min(max(0, activeIndex), items.count - 1)
    }

    private func stepIndex(_ delta: Int) {
        guard !items.isEmpty else { return }
        let next = min(max(0, safeIndex + delta), items.count - 1)
        if next != safeIndex {
            withAnimation(.spring(response: 0.42, dampingFraction: 0.78)) {
                activeIndex = next
            }
            UISelectionFeedbackGenerator().selectionChanged()
        }
    }

    var body: some View {
        if items.isEmpty {
            VStack(spacing: 12) {
                Image(systemName: "opticaldisc")
                    .font(.system(size: 40))
                    .foregroundStyle(AppTheme.textTertiary)
                Text("唱片箱还没有黑胶")
                    .font(.headline)
                    .foregroundStyle(AppTheme.textPrimary)
                Text("收藏歌曲、创建歌单或导入本地音乐后，这里会生成 3D 可翻阅的黑胶唱片箱。")
                    .font(.caption)
                    .foregroundStyle(AppTheme.textSecondary)
                    .multilineTextAlignment(.center)
            }
            .padding(28)
            .frame(maxWidth: .infinity)
            .glassCard(cornerRadius: 24)
            .padding(.horizontal, 18)
        } else {
            let current = items[safeIndex]
            let visibleIndices = Array((safeIndex...min(items.count - 1, safeIndex + 4)).reversed())

            VStack(spacing: 14) {
                // 3D Stacked Crate Area
                ZStack(alignment: .bottom) {
                    ForEach(visibleIndices, id: \.self) { idx in
                        let depth = idx - safeIndex
                        let item = items[idx]
                        let isFront = depth == 0
                        let isSpinning = isFront && currentTrackKey != nil && item.tracks.contains {
                            TrackMoodEnergyAnalyzer.trackKey(for: $0) == currentTrackKey
                        }
                        let yOffset = CGFloat(-depth * 26) + (isFront ? max(-18, min(18, dragOffsetY * 0.14)) : 0)
                        let scale = max(0.72, 1.0 - CGFloat(depth) * 0.065)
                        let rotX = isFront ? Double(max(-8, min(8, dragOffsetY * 0.04))) : (-6.0 - Double(depth) * 2.5)
                        let opacity = max(0.26, 1.0 - Double(depth) * 0.18)

                        VinylSleeveCard(
                            item: item,
                            isFront: isFront,
                            isSpinning: isSpinning,
                            onTap: {
                                if isFront {
                                    onPlayItem(item)
                                } else {
                                    withAnimation(.spring(response: 0.42, dampingFraction: 0.78)) {
                                        activeIndex = idx
                                    }
                                    UISelectionFeedbackGenerator().selectionChanged()
                                }
                            }
                        )
                        .offset(y: yOffset)
                        .scaleEffect(scale)
                        .rotation3DEffect(.degrees(rotX), axis: (x: 1, y: 0, z: 0), perspective: 0.45)
                        .opacity(opacity)
                        .zIndex(Double(10 - depth))
                    }
                }
                .frame(height: 340)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 12)
                        .onChanged { value in
                            dragOffsetY = value.translation.height
                        }
                        .onEnded { value in
                            if value.translation.height < -48 {
                                stepIndex(1)
                            } else if value.translation.height > 48 {
                                stepIndex(-1)
                            }
                            withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                                dragOffsetY = 0
                            }
                        }
                )
                .padding(.horizontal, 18)

                // Step controls
                HStack(spacing: 14) {
                    Button {
                        stepIndex(-1)
                    } label: {
                        Image(systemName: "chevron.up")
                            .font(.subheadline.weight(.bold))
                            .frame(width: 34, height: 34)
                            .background(AppTheme.surfacePill, in: Circle())
                    }
                    .disabled(safeIndex == 0)
                    .foregroundStyle(safeIndex == 0 ? AppTheme.textTertiary : AppTheme.textPrimary)

                    Text("\(safeIndex + 1) / \(items.count) · 上下滑动翻碟")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppTheme.textSecondary)

                    Button {
                        stepIndex(1)
                    } label: {
                        Image(systemName: "chevron.down")
                            .font(.subheadline.weight(.bold))
                            .frame(width: 34, height: 34)
                            .background(AppTheme.surfacePill, in: Circle())
                    }
                    .disabled(safeIndex >= items.count - 1)
                    .foregroundStyle(safeIndex >= items.count - 1 ? AppTheme.textTertiary : AppTheme.textPrimary)
                }

                // Action buttons
                HStack(spacing: 12) {
                    Button {
                        onPlayItem(current)
                    } label: {
                        Label("立即播放", systemImage: "play.fill")
                            .font(.subheadline.weight(.bold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 13)
                            .foregroundStyle(AppTheme.accentInkForeground)
                            .background(AppTheme.accentInk, in: Capsule())
                    }
                    .buttonStyle(TactileScaleButtonStyle())

                    Button {
                        onOpenItem(current)
                    } label: {
                        Label("打开列表", systemImage: "music.note.list")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 13)
                            .foregroundStyle(AppTheme.textPrimary)
                            .background(AppTheme.surfacePill, in: Capsule())
                            .overlay(Capsule().strokeBorder(AppTheme.borderHairline, lineWidth: 0.8))
                    }
                    .buttonStyle(TactileScaleButtonStyle())
                }
                .padding(.horizontal, 18)
            }
        }
    }
}

private struct VinylSleeveCard: View {
    let item: VinylCrateEntry
    let isFront: Bool
    let isSpinning: Bool
    let onTap: () -> Void

    @State private var spinAngle: Double = 0

    var body: some View {
        ZStack(alignment: .trailing) {
            // Peeking glossy vinyl disc behind front sleeve
            Canvas { ctx, size in
                let r = min(size.width, size.height) / 2
                let c = CGPoint(x: size.width / 2, y: size.height / 2)
                let discGradient = Gradient(colors: [
                    Color(red: 0.17, green: 0.18, blue: 0.23),
                    Color(red: 0.06, green: 0.07, blue: 0.10),
                    Color(red: 0.11, green: 0.12, blue: 0.17)
                ])
                ctx.fill(
                    Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)),
                    with: .radialGradient(discGradient, center: c, startRadius: 4, endRadius: r)
                )
                for step in 1...6 {
                    let gr = r * (0.38 + Double(step) * 0.09)
                    ctx.stroke(
                        Path(ellipseIn: CGRect(x: c.x - gr, y: c.y - gr, width: gr * 2, height: gr * 2)),
                        with: .color(Color.white.opacity(0.085)),
                        lineWidth: 1
                    )
                }
                let labelR = r * 0.30
                ctx.fill(
                    Path(ellipseIn: CGRect(x: c.x - labelR, y: c.y - labelR, width: labelR * 2, height: labelR * 2)),
                    with: .linearGradient(
                        Gradient(colors: [item.gradientStart, item.gradientEnd]),
                        startPoint: CGPoint(x: c.x - labelR, y: c.y - labelR),
                        endPoint: CGPoint(x: c.x + labelR, y: c.y + labelR)
                    )
                )
                let holeR = r * 0.07
                ctx.fill(
                    Path(ellipseIn: CGRect(x: c.x - holeR, y: c.y - holeR, width: holeR * 2, height: holeR * 2)),
                    with: .color(Color(red: 0.05, green: 0.06, blue: 0.09))
                )
            }
            .frame(width: 192, height: 192)
            .rotationEffect(.degrees(spinAngle))
            .offset(x: isFront ? 42 : 0)
            .animation(.spring(response: 0.45, dampingFraction: 0.72), value: isFront)

            // Album sleeve card
            Button(action: onTap) {
                VStack(alignment: .leading) {
                    HStack(alignment: .top) {
                        Text(item.badge)
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(Color.white.opacity(0.24), in: Capsule())

                        Spacer()

                        ArtworkView(url: item.artworkURL, seed: item.id, cornerRadius: 16)
                            .frame(width: 76, height: 76)
                            .shadow(color: Color.black.opacity(0.25), radius: 8, y: 4)
                    }

                    Spacer()

                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.title)
                            .font(.title3.weight(.heavy))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Text(item.subtitle)
                            .font(.caption)
                            .foregroundStyle(Color.white.opacity(0.88))
                            .lineLimit(1)
                    }
                }
                .padding(18)
                .frame(maxWidth: .infinity)
                .frame(height: 228)
                .background(
                    LinearGradient(
                        colors: [item.gradientStart, item.gradientEnd],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    in: RoundedRectangle(cornerRadius: 24, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.42), lineWidth: 1)
                )
                .shadow(color: item.gradientStart.opacity(isFront ? 0.35 : 0.14), radius: isFront ? 18 : 8, y: isFront ? 10 : 4)
            }
            .buttonStyle(.plain)
        }
        .padding(.trailing, 34)
        .onAppear {
            if isSpinning {
                withAnimation(.linear(duration: 8).repeatForever(autoreverses: false)) {
                    spinAngle = 360
                }
            }
        }
        .onChange(of: isSpinning) { _, spinning in
            if spinning {
                withAnimation(.linear(duration: 8).repeatForever(autoreverses: false)) {
                    spinAngle += 360
                }
            }
        }
    }
}

// MARK: - 3. Music Universe Canvas (音乐星图)

private struct MusicUniverseSection: View {
    let tracks: [Track]
    let profilesByKey: [String: TrackMoodProfile]
    let onPlayTrack: ([Track], Int) -> Void

    @State private var pan: CGSize = .zero
    @State private var lastPan: CGSize = .zero
    @State private var scale: CGFloat = 1.0
    @State private var lastScale: CGFloat = 1.0

    private var displayTracks: [Track] {
        // Order tracks by mood quadrant then artist so clusters stay visually cohesive.
        let sorted = tracks.sorted { lhs, rhs in
            let lk = TrackMoodEnergyAnalyzer.trackKey(for: lhs)
            let rk = TrackMoodEnergyAnalyzer.trackKey(for: rhs)
            let lq = profilesByKey[lk]?.quadrant.rawValue ?? ""
            let rq = profilesByKey[rk]?.quadrant.rawValue ?? ""
            if lq != rq { return lq < rq }
            return lhs.artist < rhs.artist
        }
        return Array(sorted.prefix(12))
    }

    var body: some View {
        VStack(spacing: 12) {
            GeometryReader { geo in
                let cx = geo.size.width / 2
                let cy = geo.size.height / 2
                let offsets = nodeOffsets(count: displayTracks.count)

                ZStack {
                    // Starfield, glowing orbits & constellation connectors
                    Canvas { ctx, size in
                        let mid = CGPoint(x: size.width / 2, y: size.height / 2)
                        ctx.translateBy(x: pan.width, y: pan.height)
                        ctx.translateBy(x: mid.x, y: mid.y)
                        ctx.scaleBy(x: scale, y: scale)

                        // Glowing concentric elliptical orbits
                        for (rx, ry, alpha) in [(115.0, 90.0, 0.28), (210.0, 165.0, 0.20)] {
                            let rect = CGRect(x: -rx, y: -ry, width: rx * 2, height: ry * 2)
                            ctx.stroke(
                                Path(ellipseIn: rect),
                                with: .color(AppTheme.accentPrimary.opacity(alpha)),
                                style: StrokeStyle(lineWidth: 1.1, dash: [5, 7])
                            )
                        }

                        // Twinkling ambient background stars
                        for s in 0..<28 {
                            let angle = Double(s) * 2.39996
                            let dist = 40.0 + Double((s * 37) % 210)
                            let sx = cos(angle) * dist
                            let sy = sin(angle) * dist * 0.8
                            let r = (s % 3 == 0) ? 2.2 : 1.3
                            ctx.fill(
                                Path(ellipseIn: CGRect(x: sx - r, y: sy - r, width: r * 2, height: r * 2)),
                                with: .color(Color.white.opacity(0.45))
                            )
                        }

                        // Constellation connectors
                        if offsets.count >= 2 {
                            for i in 0..<(offsets.count - 1) {
                                let p1 = offsets[i]
                                let p2 = offsets[i + 1]
                                let key = TrackMoodEnergyAnalyzer.trackKey(for: displayTracks[i])
                                let col = profilesByKey[key].map { moodColor(for: $0.quadrant) } ?? AppTheme.accentPrimary
                                var path = Path()
                                path.move(to: p1)
                                path.addLine(to: p2)
                                ctx.stroke(path, with: .color(col.opacity(0.32)), lineWidth: 1.6)
                            }
                        }
                    }

                    if displayTracks.isEmpty {
                        VStack(spacing: 6) {
                            Image(systemName: "sparkles")
                                .font(.largeTitle)
                                .foregroundStyle(AppTheme.accentPrimary)
                            Text("音乐星图待点亮")
                                .font(.headline)
                                .foregroundStyle(AppTheme.textPrimary)
                            Text("导入音源或收藏歌曲后，这里会生成按情绪与歌手聚类的可交互星图。")
                                .font(.caption)
                                .foregroundStyle(AppTheme.textSecondary)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 28)
                        }
                    } else {
                        ZStack {
                            ForEach(Array(displayTracks.enumerated()), id: \.offset) { idx, track in
                                let pt = offsets[idx]
                                let tilt = idx.isMultiple(of: 2) ? -3.5 : 3.5
                                let key = TrackMoodEnergyAnalyzer.trackKey(for: track)
                                let clusterColor = profilesByKey[key].map { moodColor(for: $0.quadrant) } ?? AppTheme.accentPrimary

                                Button {
                                    onPlayTrack(displayTracks, idx)
                                } label: {
                                    HStack(spacing: 8) {
                                        ArtworkView(url: track.artworkURL, seed: track.id, cornerRadius: 10)
                                            .frame(width: 38, height: 38)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(track.title)
                                                .font(.caption.weight(.bold))
                                                .foregroundStyle(AppTheme.textPrimary)
                                                .lineLimit(1)
                                            HStack(spacing: 4) {
                                                Circle()
                                                    .fill(clusterColor)
                                                    .frame(width: 6, height: 6)
                                                Text(track.artist)
                                                    .font(.caption2)
                                                    .foregroundStyle(AppTheme.textSecondary)
                                                    .lineLimit(1)
                                            }
                                        }
                                    }
                                    .padding(8)
                                    .frame(width: 148, alignment: .leading)
                                    .glassCard(cornerRadius: 16, tint: clusterColor)
                                    .rotationEffect(.degrees(tilt))
                                }
                                .buttonStyle(.plain)
                                .position(x: cx + pt.x, y: cy + pt.y)
                            }
                        }
                        .scaleEffect(scale)
                        .offset(pan)
                    }

                    // Top-left gesture hint pill
                    Text("双指缩放 · 自由拖拽探索")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(AppTheme.textSecondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(AppTheme.surfacePill, in: Capsule())
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .padding(12)

                    // Bottom-right recenter button
                    Button {
                        withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) {
                            pan = .zero
                            lastPan = .zero
                            scale = 1.0
                            lastScale = 1.0
                        }
                    } label: {
                        Image(systemName: "scope")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.accentPrimary)
                            .frame(width: 38, height: 38)
                            .background(AppTheme.surfacePill, in: Circle())
                            .overlay(Circle().strokeBorder(AppTheme.borderHairline, lineWidth: 0.8))
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .padding(12)
                }
                .clipped()
                .contentShape(Rectangle())
                .gesture(
                    DragGesture()
                        .onChanged { value in
                            let nx = lastPan.width + value.translation.width
                            let ny = lastPan.height + value.translation.height
                            pan = CGSize(
                                width: max(-280, min(280, nx)),
                                height: max(-220, min(220, ny))
                            )
                        }
                        .onEnded { _ in
                            lastPan = pan
                        }
                )
                .simultaneousGesture(
                    MagnificationGesture()
                        .onChanged { value in
                            scale = max(0.68, min(1.65, lastScale * value))
                        }
                        .onEnded { _ in
                            lastScale = scale
                        }
                )
            }
            .frame(height: 430)
            .glassCard(cornerRadius: 28, liveBlur: true)
            .padding(.horizontal, 16)
        }
    }

    private func nodeOffsets(count: Int) -> [CGPoint] {
        guard count > 0 else { return [] }
        return (0..<count).map { idx in
            let isInner = idx < 4
            let ringX: CGFloat = isInner ? 105 : 195
            let ringY: CGFloat = isInner ? 82 : 152
            let countInRing = isInner ? min(4, count) : max(1, count - 4)
            let idxInRing = isInner ? idx : idx - 4
            let angle = Double(idxInRing) * (2.0 * .pi / Double(countInRing)) + (isInner ? 0.15 : 0.42)
            return CGPoint(x: cos(angle) * ringX, y: sin(angle) * ringY)
        }
    }
}

// MARK: - 4. Sound Filmstrip Timeline (声波胶片时间轴)

private struct SoundFilmstripSection: View {
    let tracks: [Track]
    let historyMeta: (lastPlayedByKey: [String: Date], playCountByKey: [String: Int])
    let profilesByKey: [String: TrackMoodProfile]
    let currentTrackKey: String?
    let onPlayTrack: ([Track], Int) -> Void

    var body: some View {
        if tracks.isEmpty {
            VStack(spacing: 12) {
                Image(systemName: "film")
                    .font(.system(size: 40))
                    .foregroundStyle(AppTheme.textTertiary)
                Text("听歌日记还是空白胶片")
                    .font(.headline)
                    .foregroundStyle(AppTheme.textPrimary)
                Text("播放几首喜欢的歌后，这里会自动冲印出你的声波胶片时间轴。")
                    .font(.caption)
                    .foregroundStyle(AppTheme.textSecondary)
                    .multilineTextAlignment(.center)
            }
            .padding(28)
            .frame(maxWidth: .infinity)
            .glassCard(cornerRadius: 24)
            .padding(.horizontal, 18)
        } else {
            let slice = Array(tracks.prefix(24))
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("声波胶片走廊")
                            .font(.headline.bold())
                            .foregroundStyle(AppTheme.textPrimary)
                        Text("横向滑动回放声音记忆 · 点击任意胶片帧即刻开播")
                            .font(.caption)
                            .foregroundStyle(AppTheme.textSecondary)
                    }
                    Spacer()
                    GlassBadge(text: "\(slice.count) 帧", tint: AppTheme.accentPrimary)
                }
                .padding(.horizontal, 18)

                // Cinematic horizontal filmstrip reel
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 14) {
                        ForEach(Array(slice.enumerated()), id: \.offset) { idx, track in
                            let key = TrackMoodEnergyAnalyzer.trackKey(for: track)
                            let playedAt = historyMeta.lastPlayedByKey[key] ?? Date().addingTimeInterval(Double(-idx * 1800))
                            let playCount = max(1, historyMeta.playCountByKey[key] ?? 1)
                            let isPlaying = currentTrackKey == key
                            let mood = profilesByKey[key]?.quadrant ?? .brightBreezy
                            let stamp = formatFilmstripTimestamp(playedAt)

                            Button {
                                onPlayTrack(slice, idx)
                            } label: {
                                VStack(spacing: 10) {
                                    sprocketRow(count: 9)

                                    HStack {
                                        Text("\(stamp.day) \(stamp.time)")
                                            .font(.caption2.monospacedDigit().weight(.bold))
                                            .foregroundStyle(isPlaying ? AppTheme.accentPrimary : AppTheme.textSecondary)
                                        Spacer()
                                        Text(stamp.period)
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(moodColor(for: mood))
                                    }

                                    ArtworkView(url: track.artworkURL, seed: track.id, cornerRadius: 14)
                                        .frame(width: 176, height: 126)

                                    // Acoustic waveform strip
                                    waveformStrip(seed: key, energy: profilesByKey[key]?.energy ?? 0.55, tint: moodColor(for: mood))
                                        .frame(height: 26)

                                    HStack(alignment: .center) {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(track.title)
                                                .font(.subheadline.weight(.bold))
                                                .foregroundStyle(AppTheme.textPrimary)
                                                .lineLimit(1)
                                            Text(track.artist)
                                                .font(.caption2)
                                                .foregroundStyle(AppTheme.textSecondary)
                                                .lineLimit(1)
                                        }
                                        Spacer()
                                        Text("\(playCount)次")
                                            .font(.caption2.monospacedDigit().weight(.bold))
                                            .foregroundStyle(AppTheme.accentPrimary)
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 3)
                                            .background(AppTheme.accentPrimary.opacity(0.14), in: Capsule())
                                    }

                                    sprocketRow(count: 9)
                                }
                                .padding(12)
                                .frame(width: 204)
                                .glassCard(cornerRadius: 20, tint: moodColor(for: mood))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                                        .strokeBorder(
                                            isPlaying ? AppTheme.accentPrimary : Color.clear,
                                            lineWidth: 1.5
                                        )
                                )
                                .rotationEffect(.degrees(idx.isMultiple(of: 2) ? -1.8 : 1.6))
                            }
                            .buttonStyle(TactileScaleButtonStyle())
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 8)
                }

                // Vertical frosted timestamp rail summary (matching Android diary flow)
                VStack(spacing: 10) {
                    ForEach(Array(slice.prefix(8).enumerated()), id: \.offset) { idx, track in
                        let key = TrackMoodEnergyAnalyzer.trackKey(for: track)
                        let playedAt = historyMeta.lastPlayedByKey[key] ?? Date().addingTimeInterval(Double(-idx * 1800))
                        let playCount = max(1, historyMeta.playCountByKey[key] ?? 1)
                        let stamp = formatFilmstripTimestamp(playedAt)
                        let isPlaying = currentTrackKey == key

                        Button {
                            onPlayTrack(slice, idx)
                        } label: {
                            HStack(spacing: 10) {
                                VStack(alignment: .trailing, spacing: 1) {
                                    Text(stamp.day)
                                        .font(.caption2.weight(.bold))
                                        .foregroundStyle(isPlaying ? AppTheme.accentPrimary : AppTheme.textPrimary)
                                    Text("\(stamp.time) · \(stamp.period)")
                                        .font(.system(size: 10, design: .monospaced))
                                        .foregroundStyle(AppTheme.textSecondary)
                                }
                                .frame(width: 72, alignment: .trailing)

                                Circle()
                                    .fill(isPlaying ? AppTheme.accentPrimary : AppTheme.accentSecondary)
                                    .frame(width: isPlaying ? 10 : 7, height: isPlaying ? 10 : 7)

                                ArtworkView(url: track.artworkURL, seed: track.id, cornerRadius: 10)
                                    .frame(width: 40, height: 40)

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(track.title)
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(AppTheme.textPrimary)
                                        .lineLimit(1)
                                    Text(track.artist)
                                        .font(.caption2)
                                        .foregroundStyle(AppTheme.textSecondary)
                                        .lineLimit(1)
                                }

                                Spacer()

                                Text("\(playCount)次")
                                    .font(.caption2.monospacedDigit().weight(.semibold))
                                    .foregroundStyle(AppTheme.textSecondary)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .glassCard(cornerRadius: 16)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
            }
        }
    }

    private func sprocketRow(count: Int) -> some View {
        HStack {
            ForEach(0..<count, id: \.self) { _ in
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(AppTheme.borderHairline.opacity(0.65))
                    .frame(width: 10, height: 4)
                if count > 1 {
                    Spacer(minLength: 2)
                }
            }
        }
    }

    private func waveformStrip(seed: String, energy: Double, tint: Color) -> some View {
        let barCount = 24
        var hash: UInt64 = 5381
        for b in seed.utf8 { hash = ((hash << 5) &+ hash) &+ UInt64(b) }
        return HStack(alignment: .center, spacing: 3) {
            ForEach(0..<barCount, id: \.self) { i in
                let mixed = (hash &+ UInt64(i * 2654435761)) % 100
                let base = 0.22 + (Double(mixed) / 100.0) * (0.45 + energy * 0.33)
                Capsule()
                    .fill(tint.opacity(0.75))
                    .frame(maxWidth: .infinity)
                    .frame(height: max(5, CGFloat(base) * 24))
            }
        }
    }

    private func formatFilmstripTimestamp(_ date: Date) -> (day: String, time: String, period: String) {
        let cal = Calendar.current
        let dayLabel: String
        if cal.isDateInToday(date) {
            dayLabel = "今天"
        } else if cal.isDateInYesterday(date) {
            dayLabel = "昨天"
        } else {
            let df = DateFormatter()
            df.dateFormat = "MM/dd"
            dayLabel = df.string(from: date)
        }
        let tf = DateFormatter()
        tf.dateFormat = "HH:mm"
        let timeLabel = tf.string(from: date)
        let hour = cal.component(.hour, from: date)
        let period: String
        switch hour {
        case 0...4: period = "深夜"
        case 5...8: period = "清晨"
        case 9...11: period = "上午"
        case 12...16: period = "午后"
        case 17...19: period = "傍晚"
        default: period = "夜晚"
        }
        return (dayLabel, timeLabel, period)
    }
}

// MARK: - Shared Color Mapping

private func moodColor(for quadrant: MoodQuadrant) -> Color {
    switch quadrant {
    case .energeticRhythm: return Color(red: 0.96, green: 0.62, blue: 0.04)
    case .brightBreezy: return Color(red: 0.06, green: 0.72, blue: 0.50)
    case .healingCalm: return Color(red: 0.39, green: 0.40, blue: 0.95)
    case .lateNightGroove: return Color(red: 0.92, green: 0.28, blue: 0.60)
    }
}
