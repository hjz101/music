import MusicCore
import SwiftUI

// MARK: - 1. Full-Library Duplicate Scanner & Merger

struct DuplicateScannerView: View {
    @Environment(AppEnvironment.self) private var env
    @State private var groups: [DuplicateTrackGroup] = []
    @State private var selectedPrimaryByGroupId: [String: String] = [:]
    @State private var mergedGroupIds: Set<String> = []
    @State private var noticeMessage: String?
    @State private var hasScanned = false

    var body: some View {
        ZStack {
            PastelMeshBackground(artworkURL: env.playerService.currentTrack?.artworkURL, artworkOpacity: 0.14)

            List {
                if let noticeMessage {
                    Section {
                        HStack {
                            Text(noticeMessage)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(AppTheme.accentPrimary)
                            Spacer()
                            Button("知道了") { self.noticeMessage = nil }
                                .font(.caption.weight(.semibold))
                        }
                        .listRowBackground(AppTheme.surfaceRowActive)
                    }
                }

                if groups.isEmpty {
                    ContentUnavailableView(
                        hasScanned ? "曲库很干净" : "全库重复歌曲扫描",
                        systemImage: hasScanned ? "checkmark.seal.fill" : "square.stack.3d.up.slash",
                        description: Text(hasScanned
                            ? "收藏、歌单与本地曲库中未发现跨源或同源重复曲目。"
                            : "扫描收藏、歌单与本地曲库中的重复版本，保留高音质/本地主版本并合并引用。")
                    )
                    .listRowBackground(Color.clear)
                } else {
                    Section {
                        Button {
                            mergeAllGroups()
                        } label: {
                            Label("一键全部合并（\(groups.count) 组）", systemImage: "wand.and.stars")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(AppTheme.accentPrimary)
                        .listRowBackground(Color.clear)
                    }

                    ForEach(groups) { group in
                        let chosenId = selectedPrimaryByGroupId[group.id] ?? group.recommendedPrimaryId
                        Section {
                            ForEach(group.items) { item in
                                Button {
                                    selectedPrimaryByGroupId[group.id] = item.id
                                } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: chosenId == item.id ? "checkmark.circle.fill" : "circle")
                                            .foregroundStyle(chosenId == item.id ? AppTheme.accentPrimary : AppTheme.textTertiary)
                                        VStack(alignment: .leading, spacing: 3) {
                                            HStack(spacing: 6) {
                                                Text(item.track.title)
                                                    .font(.subheadline.weight(.medium))
                                                    .foregroundStyle(AppTheme.textPrimary)
                                                    .lineLimit(1)
                                                if item.id == group.recommendedPrimaryId {
                                                    Text("推荐")
                                                        .font(.caption2.weight(.semibold))
                                                        .padding(.horizontal, 6)
                                                        .padding(.vertical, 2)
                                                        .background(AppTheme.accentPrimary.opacity(0.15), in: Capsule())
                                                        .foregroundStyle(AppTheme.accentPrimary)
                                                }
                                            }
                                            Text("\(item.track.artist) · \(sourceBadge(item.track))")
                                                .font(.caption)
                                                .foregroundStyle(AppTheme.textSecondary)
                                                .lineLimit(1)
                                            Text(item.locations.joined(separator: " / "))
                                                .font(.caption2)
                                                .foregroundStyle(AppTheme.textTertiary)
                                                .lineLimit(1)
                                        }
                                        Spacer()
                                    }
                                }
                                .buttonStyle(.plain)
                                .listRowBackground(AppTheme.surfaceRow)
                            }

                            Button {
                                mergeGroup(group, primaryId: chosenId)
                            } label: {
                                Label("合并此组至所选主版本", systemImage: "arrow.triangle.merge")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(AppTheme.accentPrimary)
                            }
                            .listRowBackground(AppTheme.surfaceRowActive)
                        } header: {
                            Text("\(group.displayTitle) — \(group.displayArtist)（\(group.items.count) 个版本）")
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
        }
        .navigationTitle("重复歌曲扫描")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("重新扫描") {
                    mergedGroupIds.removeAll()
                    runScan()
                }
            }
        }
        .onAppear {
            if !hasScanned { runScan() }
        }
    }

    private func runScan() {
        let playlistTuples = env.libraryStore.playlists.map { ($0.name, $0.decodedTracks()) }
        let downloadedKeys = Set(env.downloadManager.downloadedRecords.map(\.trackKey))
        let found = LibraryDuplicateScanner.scan(
            favorites: env.libraryStore.favorites,
            playlists: playlistTuples,
            localTracks: env.localLibraryManager.allTracks,
            downloadedKeys: downloadedKeys
        ).filter { !mergedGroupIds.contains($0.id) }
        groups = found
        selectedPrimaryByGroupId = Dictionary(uniqueKeysWithValues: found.map { ($0.id, $0.recommendedPrimaryId) })
        hasScanned = true
    }

    private func mergeGroup(_ group: DuplicateTrackGroup, primaryId: String) {
        guard let primary = group.items.first(where: { $0.id == primaryId })?.track else { return }
        var replacedCount = 0
        let hasLocalNonPrimary = group.items.contains { $0.id != primaryId && $0.track.sourceKind == .local }
        for item in group.items where item.id != primaryId {
            let changed = env.migrateTrack(item.track, to: primary)
            if changed > 0 { replacedCount += 1 }
        }
        mergedGroupIds.insert(group.id)
        runScan()
        let localNote = hasLocalNonPrimary ? "；本地原始音频文件已保留" : ""
        noticeMessage = "已合并「\(primary.title)」（同步更新 \(replacedCount) 处引用及历史/标签/评分\(localNote)）"
    }

    private func mergeAllGroups() {
        let snapshot = groups
        var mergedGroups = 0
        for group in snapshot {
            let primaryId = selectedPrimaryByGroupId[group.id] ?? group.recommendedPrimaryId
            guard let primary = group.items.first(where: { $0.id == primaryId })?.track else { continue }
            for item in group.items where item.id != primaryId {
                env.migrateTrack(item.track, to: primary)
            }
            mergedGroupIds.insert(group.id)
            mergedGroups += 1
        }
        runScan()
        noticeMessage = "已完成全部 \(mergedGroups) 组重复合并（收藏、歌单、听歌记录与标签已统一，本地原始音频文件已保留）。"
    }

    private func sourceBadge(_ track: Track) -> String {
        switch track.sourceKind {
        case .local: return "本地音频"
        case .webdav: return "WebDAV"
        case .opensubsonic: return "Subsonic"
        case .jellyfin: return "Jellyfin/Emby"
        case .plex: return "Plex"
        case .podcast: return "播客/广播"
        case .plugin: return track.platformCode?.displayName ?? track.sourceId
        }
    }
}

// MARK: - 2. Playlist Set Operations (Union / Intersection / Difference)

struct PlaylistSetOpsSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    @State private var selectedIds: [String] = []
    @State private var operation: PlaylistSetOperation = .union
    @State private var matchMode: PlaylistMatchMode = .normalizedTitleArtist
    @State private var resultName = ""
    @State private var noticeMessage: String?

    var body: some View {
        let playlists = env.libraryStore.playlists
        let selectedPlaylists = selectedIds.compactMap { id in
            playlists.first(where: { $0.playlistId == id })
        }
        let previewTracks = selectedPlaylists.count >= 2
            ? PlaylistSetOperations.compute(
                operation: operation,
                playlists: selectedPlaylists.map { $0.decodedTracks() },
                matchMode: matchMode
            )
            : []

        NavigationStack {
            ZStack {
                PastelMeshBackground(artworkURL: env.playerService.currentTrack?.artworkURL, artworkOpacity: 0.14)

                List {
                    if let noticeMessage {
                        Section {
                            Text(noticeMessage)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(AppTheme.accentPrimary)
                                .listRowBackground(AppTheme.surfaceRowActive)
                        }
                    }

                    Section("运算方式") {
                        Picker("集合运算", selection: $operation) {
                            ForEach(PlaylistSetOperation.allCases) { op in
                                Text(op.displayName).tag(op)
                            }
                        }
                        .pickerStyle(.segmented)
                        .listRowBackground(AppTheme.surfaceRow)

                        Picker("匹配规则", selection: $matchMode) {
                            ForEach(PlaylistMatchMode.allCases) { mode in
                                Text(mode.displayName).tag(mode)
                            }
                        }
                        .listRowBackground(AppTheme.surfaceRow)
                    }

                    Section(operation == .difference
                        ? "选择歌单（第 1 个为主歌单，后续为排除项）"
                        : "选择参与运算的歌单（至少 2 个）") {
                        if playlists.count < 2 {
                            Text("至少需要 2 个自建歌单才能执行歌单运算。")
                                .font(.caption)
                                .foregroundStyle(AppTheme.textSecondary)
                                .listRowBackground(AppTheme.surfaceRow)
                        } else {
                            ForEach(playlists, id: \.playlistId) { pl in
                                let orderIndex = selectedIds.firstIndex(of: pl.playlistId)
                                Button {
                                    if let idx = orderIndex {
                                        selectedIds.remove(at: idx)
                                    } else {
                                        selectedIds.append(pl.playlistId)
                                    }
                                } label: {
                                    HStack {
                                        if let idx = orderIndex {
                                            Text("\(idx + 1)")
                                                .font(.caption2.bold().monospacedDigit())
                                                .frame(width: 22, height: 22)
                                                .background(AppTheme.accentPrimary, in: Circle())
                                                .foregroundStyle(.white)
                                        } else {
                                            Image(systemName: "circle")
                                                .foregroundStyle(AppTheme.textTertiary)
                                        }
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(pl.name)
                                                .font(.subheadline.weight(.medium))
                                                .foregroundStyle(AppTheme.textPrimary)
                                            Text("\(pl.decodedTracks().count) 首")
                                                .font(.caption2)
                                                .foregroundStyle(AppTheme.textSecondary)
                                        }
                                        Spacer()
                                        if operation == .difference, let idx = orderIndex {
                                            Text(idx == 0 ? "主歌单" : "排除")
                                                .font(.caption2.weight(.semibold))
                                                .foregroundStyle(idx == 0 ? AppTheme.accentPrimary : .red)
                                        }
                                    }
                                }
                                .buttonStyle(.plain)
                                .listRowBackground(AppTheme.surfaceRow)
                            }
                        }
                    }

                    if selectedPlaylists.count >= 2 {
                        Section("预览结果（\(previewTracks.count) 首）") {
                            TextField("新歌单名称（留空自动命名）", text: $resultName)
                                .font(.subheadline)
                                .listRowBackground(AppTheme.surfaceRow)

                            HStack(spacing: 12) {
                                Button {
                                    let finalName = resultName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                        ? defaultName(playlists: selectedPlaylists)
                                        : resultName.trimmingCharacters(in: .whitespacesAndNewlines)
                                    guard let created = env.libraryStore.importPlaylist(name: finalName, tracks: previewTracks) else { return }
                                    noticeMessage = "已创建新歌单「\(created.name)」（\(created.decodedTracks().count) 首）"
                                    resultName = ""
                                } label: {
                                    Label("存为新歌单", systemImage: "text.badge.plus")
                                        .font(.subheadline.weight(.semibold))
                                        .frame(maxWidth: .infinity)
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(AppTheme.accentPrimary)
                                .disabled(previewTracks.isEmpty)

                                Button {
                                    env.playerService.play(tracks: previewTracks, startIndex: 0)
                                    dismiss()
                                } label: {
                                    Label("直接播放", systemImage: "play.fill")
                                        .font(.subheadline.weight(.semibold))
                                        .frame(maxWidth: .infinity)
                                }
                                .buttonStyle(.bordered)
                                .disabled(previewTracks.isEmpty)
                            }
                            .listRowBackground(Color.clear)

                            ForEach(Array(previewTracks.prefix(15)), id: \.self) { track in
                                TrackRowContent(
                                    track: track,
                                    isPlaying: false,
                                    isDownloaded: env.downloadManager.isDownloaded(track)
                                )
                                .listRowBackground(AppTheme.surfaceRow)
                            }
                            if previewTracks.count > 15 {
                                Text("...另有 \(previewTracks.count - 15) 首歌曲")
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.textSecondary)
                                    .listRowBackground(AppTheme.surfaceRow)
                            }
                        }
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .libraryWriteFeedback(env.libraryStore)
            .navigationTitle("歌单集合运算")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }

    private func defaultName(playlists: [UserPlaylistRecord]) -> String {
        let names = playlists.prefix(2).map(\.name).joined(separator: " + ")
        switch operation {
        case .union: return "合并：\(names)"
        case .intersection: return "交集：\(names)"
        case .difference: return "差集：\(playlists.first?.name ?? "歌单")"
        }
    }
}

// MARK: - 3. Batch Filename Smart Tag Inference for Local Tracks

struct BatchFilenameTagSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    @State private var swapArtistTitle = false
    @State private var overwriteExistingOverrides = false
    @State private var onlyMissingArtist = true
    @State private var noticeMessage: String?

    private struct PreviewItem: Identifiable {
        var id: String { "\(track.sourceId)::\(track.id)" }
        let track: Track
        let parsed: ParsedFilenameMetadata
    }

    var body: some View {
        let allLocal = env.localLibraryManager.allTracks
        let candidates = buildCandidates(from: allLocal)

        NavigationStack {
            ZStack {
                PastelMeshBackground(artworkURL: env.playerService.currentTrack?.artworkURL, artworkOpacity: 0.14)

                List {
                    if let noticeMessage {
                        Section {
                            Text(noticeMessage)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(AppTheme.accentPrimary)
                                .listRowBackground(AppTheme.surfaceRowActive)
                        }
                    }

                    Section("反推规则（无损覆盖，不修改原始音频文件）") {
                        Picker("文件名格式", selection: $swapArtistTitle) {
                            Text("歌手 - 歌名").tag(false)
                            Text("歌名 - 歌手").tag(true)
                        }
                        .pickerStyle(.segmented)
                        .listRowBackground(AppTheme.surfaceRow)

                        Toggle("仅处理缺少歌手的曲目", isOn: $onlyMissingArtist)
                            .tint(AppTheme.accentPrimary)
                            .listRowBackground(AppTheme.surfaceRow)

                        Toggle("覆盖已有手动标签", isOn: $overwriteExistingOverrides)
                            .tint(AppTheme.accentPrimary)
                            .listRowBackground(AppTheme.surfaceRow)
                    }

                    Section("可优化曲目预览（\(candidates.count) 首）") {
                        if candidates.isEmpty {
                            Text("当前筛选条件下没有需要反推标签的本地音频。")
                                .font(.caption)
                                .foregroundStyle(AppTheme.textSecondary)
                                .listRowBackground(AppTheme.surfaceRow)
                        } else {
                            Button {
                                applyBatch(candidates)
                            } label: {
                                Label("一键应用全部 \(candidates.count) 首标签", systemImage: "wand.and.stars")
                                    .font(.subheadline.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(AppTheme.accentPrimary)
                            .listRowBackground(Color.clear)

                            ForEach(candidates) { item in
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("原：\(item.track.title) · \(item.track.artist)")
                                        .font(.caption)
                                        .foregroundStyle(AppTheme.textTertiary)
                                        .lineLimit(1)
                                    Text("新：\(item.parsed.title) · \(item.parsed.artist ?? item.track.artist)\(item.parsed.album.map { " · 《\($0)》" } ?? "")")
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(AppTheme.textPrimary)
                                        .lineLimit(2)
                                }
                                .padding(.vertical, 2)
                                .listRowBackground(AppTheme.surfaceRow)
                            }
                        }
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .navigationTitle("文件名智能反推标签")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }

    private func buildCandidates(from tracks: [Track]) -> [PreviewItem] {
        var result: [PreviewItem] = []
        for track in tracks where track.sourceKind == .local {
            if !overwriteExistingOverrides && env.localMetadataOverrideStore.hasOverride(for: track) {
                continue
            }
            if onlyMissingArtist && EntityDetailAggregator.isMeaningfulName(track.artist) {
                continue
            }
            let rawName = FilenameMetadataParser.sourceFilename(for: track)
            guard let parsed = FilenameMetadataParser.parse(filename: rawName, swapArtistTitle: swapArtistTitle) else {
                continue
            }
            let effectiveArtist = parsed.artist ?? track.artist
            let effectiveAlbum = parsed.album ?? track.album
            let wouldChange = parsed.title != track.title
                || effectiveArtist != track.artist
                || effectiveAlbum != track.album
            guard wouldChange else { continue }
            result.append(PreviewItem(track: track, parsed: parsed))
        }
        return result
    }

    private func applyBatch(_ items: [PreviewItem]) {
        var applied = 0
        for item in items {
            let base = env.localLibraryManager.baseTrack(for: item.track)
            let existing = env.localMetadataOverrideStore.override(for: base)
            let nextTitle: String? = item.parsed.title != base.title ? item.parsed.title : existing?.title
            let nextArtist: String?
            if let parsedArtist = item.parsed.artist {
                nextArtist = parsedArtist != base.artist ? parsedArtist : existing?.artist
            } else {
                nextArtist = existing?.artist
            }
            let nextAlbum: String?
            if let parsedAlbum = item.parsed.album {
                nextAlbum = parsedAlbum != base.album ? parsedAlbum : existing?.album
            } else {
                nextAlbum = existing?.album
            }
            if (try? env.localMetadataOverrideStore.saveOverride(
                title: nextTitle,
                artist: nextArtist,
                album: nextAlbum,
                for: base
            )) != nil {
                let updated = env.localMetadataOverrideStore.applyOverride(to: base)
                env.libraryStore.updateTrackMetadata(updated)
                env.playerService.updateTrackMetadata(updated)
                applied += 1
            }
        }
        env.localLibraryManager.reapplyMetadataOverrides()
        noticeMessage = "已批量应用 \(applied) 首本地曲目标签（已保留原有未覆盖字段，可随时恢复原标签）。"
    }
}

// MARK: - 4. Cross-Source Track Migration (Single & Playlist Batch)

struct TrackSourceMigrationSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    let track: Track
    let onMigrated: ((Track) -> Void)?

    @State private var candidates: [TrackMigrationCandidate] = []
    @State private var isSearching = false
    @State private var searchTask: Task<Void, Never>?

    var body: some View {
        NavigationStack {
            ZStack {
                PastelMeshBackground(artworkURL: track.artworkURL, artworkOpacity: 0.14)

                List {
                    Section("当前曲目") {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(track.title)
                                .font(.headline)
                            Text("\(track.artist) · 来源 \(track.sourceId)")
                                .font(.caption)
                                .foregroundStyle(AppTheme.textSecondary)
                        }
                        .listRowBackground(AppTheme.surfaceRow)
                    }

                    Section("可用替代音源（\(candidates.count)）") {
                        if isSearching {
                            HStack(spacing: 10) {
                                ProgressView()
                                Text("正在全网已启用音源中检索匹配项...")
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.textSecondary)
                            }
                            .listRowBackground(AppTheme.surfaceRow)
                        } else if candidates.isEmpty {
                            Text("未找到高匹配度替代曲目，请检查已启用音源插件。")
                                .font(.caption)
                                .foregroundStyle(AppTheme.textSecondary)
                                .listRowBackground(AppTheme.surfaceRow)
                        } else {
                            ForEach(candidates) { candidate in
                                HStack(spacing: 10) {
                                    TrackRowContent(
                                        track: candidate.track,
                                        isPlaying: false,
                                        isDownloaded: env.downloadManager.isDownloaded(candidate.track)
                                    )
                                    VStack(alignment: .trailing, spacing: 4) {
                                        Text("\(Int(candidate.confidenceScore.rounded()))分")
                                            .font(.caption2.bold().monospacedDigit())
                                            .foregroundStyle(candidate.confidenceScore >= 80 ? .green : .orange)
                                        Button("换源") {
                                            env.migrateTrack(track, to: candidate.track)
                                            onMigrated?(candidate.track)
                                            dismiss()
                                        }
                                        .font(.caption.weight(.semibold))
                                        .buttonStyle(.borderedProminent)
                                        .tint(AppTheme.accentPrimary)
                                    }
                                }
                                .listRowBackground(AppTheme.surfaceRow)
                            }
                        }
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .navigationTitle("跨源换源迁移")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("重新搜索") {
                        startSearch()
                    }
                    .disabled(isSearching)
                }
            }
            .onAppear {
                if candidates.isEmpty && !isSearching {
                    startSearch()
                }
            }
            .onDisappear {
                searchTask?.cancel()
                searchTask = nil
            }
        }
    }

    private func startSearch() {
        searchTask?.cancel()
        searchTask = Task {
            isSearching = true
            defer { isSearching = false }
            let officialProviders: [any MusicSourceProvider] = PlatformAccountStore.supportedPlatforms.map {
                OfficialCatalogProvider(platform: $0)
            }
            let pluginProviders = env.pluginManager.enabledCatalogProviders().filter { $0.capabilities.contains(.search) }
            let found = await TrackSourceMigrator.findAlternatives(for: track, providers: officialProviders + pluginProviders)
            guard !Task.isCancelled else { return }
            candidates = found
        }
    }
}

struct PlaylistHealthMigrationSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    let playlistId: String
    @State private var unavailableTracks: [Track] = []
    @State private var bestCandidatesByKey: [String: TrackMigrationCandidate] = [:]
    @State private var isScanning = false
    @State private var isProbingPlayability = false
    @State private var probeProgressText: String?
    @State private var scanTask: Task<Void, Never>?
    @State private var noticeMessage: String?
    @State private var trackForManualMigration: Track?

    var body: some View {
        NavigationStack {
            ZStack {
                PastelMeshBackground(artworkURL: env.playerService.currentTrack?.artworkURL, artworkOpacity: 0.14)

                List {
                    if let noticeMessage {
                        Section {
                            Text(noticeMessage)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(AppTheme.accentPrimary)
                                .listRowBackground(AppTheme.surfaceRowActive)
                        }
                    }

                    Section {
                        Button {
                            startDeepPlayabilityProbe()
                        } label: {
                            HStack(spacing: 8) {
                                if isProbingPlayability {
                                    ProgressView().controlSize(.small)
                                } else {
                                    Image(systemName: "stethoscope")
                                }
                                Text(probeProgressText ?? "深度体检：实测整单灰歌 / 失效音源")
                                    .font(.subheadline.weight(.semibold))
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(AppTheme.accentPrimary)
                        .disabled(isProbingPlayability || isScanning)
                        .listRowBackground(Color.clear)
                    } footer: {
                        Text("除了检查已禁用的插件外，还会实际试探每首在线歌曲能否解析出可播直链，揪出版权受限/失效灰歌并跨 6 平台批量修复。")
                    }

                    if unavailableTracks.isEmpty {
                        ContentUnavailableView(
                            "未发现失效来源曲目",
                            systemImage: "checkmark.shield.fill",
                            description: Text("点击上方「深度体检」可进一步实测整张歌单中每首歌的实际可播性。")
                        )
                        .listRowBackground(Color.clear)
                    } else {
                        Section {
                            HStack(spacing: 10) {
                                Button {
                                    startBatchSearch()
                                } label: {
                                    Label(isScanning ? "检索中..." : "批量匹配替代源", systemImage: "magnifyingglass")
                                        .font(.subheadline.weight(.semibold))
                                        .frame(maxWidth: .infinity)
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(AppTheme.accentPrimary)
                                .disabled(isScanning)

                                let highConfCount = bestCandidatesByKey.values.filter { $0.confidenceScore >= 80 }.count
                                if highConfCount > 0 {
                                    Button {
                                        autoMigrateHighConfidence()
                                    } label: {
                                        Label("一键迁移(\(highConfCount))", systemImage: "arrow.triangle.2.circlepath")
                                            .font(.subheadline.weight(.semibold))
                                    }
                                    .buttonStyle(.bordered)
                                }
                            }
                            .listRowBackground(Color.clear)
                        }

                        Section("来源缺失或已禁用（\(unavailableTracks.count) 首）") {
                            ForEach(unavailableTracks, id: \.self) { track in
                                let key = "\(track.sourceId)::\(track.id)"
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(track.title)
                                                .font(.subheadline.weight(.semibold))
                                            Text("\(track.artist) · 原来源：\(track.sourceId)")
                                                .font(.caption)
                                                .foregroundStyle(AppTheme.textSecondary)
                                        }
                                        Spacer()
                                        Button("手动换源") {
                                            trackForManualMigration = track
                                        }
                                        .font(.caption.weight(.semibold))
                                        .buttonStyle(.bordered)
                                    }
                                    if let match = bestCandidatesByKey[key] {
                                        HStack {
                                            Text("推荐：\(match.providerName) · \(match.track.title)（\(Int(match.confidenceScore.rounded()))分）")
                                                .font(.caption2)
                                                .foregroundStyle(.green)
                                            Spacer()
                                            Button("应用") {
                                                env.migrateTrack(track, to: match.track)
                                                refreshUnavailable()
                                                noticeMessage = "已将「\(track.title)」迁移到 \(match.providerName)"
                                            }
                                            .font(.caption2.weight(.semibold))
                                        }
                                    }
                                }
                                .padding(.vertical, 2)
                                .listRowBackground(AppTheme.surfaceRow)
                            }
                        }
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .navigationTitle("失效曲目检测与换源")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .onAppear { refreshUnavailable() }
            .onDisappear {
                scanTask?.cancel()
                scanTask = nil
            }
            .sheet(item: $trackForManualMigration) { track in
                TrackSourceMigrationSheet(track: track) { _ in
                    refreshUnavailable()
                }
                .environment(env)
                .preferredColorScheme(env.appearanceMode.colorScheme)
            }
        }
    }

    private func refreshUnavailable() {
        let enabledPlugins = Set(env.pluginManager.installedPlugins.filter(\.isEnabled).map(\.pluginId))
        let remoteIds = Set(env.remoteLibraryManager.sources.map(\.sourceId))
        let tracks = env.libraryStore.playlists.first(where: { $0.playlistId == playlistId })?.decodedTracks() ?? []
        unavailableTracks = tracks.filter {
            TrackSourceMigrator.isTrackSourceUnavailable($0, enabledPluginIds: enabledPlugins, remoteSourceIds: remoteIds)
        }
    }

    private func startDeepPlayabilityProbe() {
        scanTask?.cancel()
        scanTask = Task {
            isProbingPlayability = true
            defer {
                isProbingPlayability = false
                probeProgressText = nil
            }
            let tracks = env.libraryStore.playlists.first(where: { $0.playlistId == playlistId })?.decodedTracks() ?? []
            guard !tracks.isEmpty else { return }
            let enabledPlugins = Set(env.pluginManager.installedPlugins.filter(\.isEnabled).map(\.pluginId))
            let remoteIds = Set(env.remoteLibraryManager.sources.map(\.sourceId))
            let resolverEngine = PlaybackResolver(preferExternalResolvers: true)
            let officialResolver = OfficialAccountMediaResolver()
            let resolvers: [any MediaURLResolver] = {
                let plugins = env.pluginManager.enabledMediaResolvers()
                if env.platformAccountStore.preferOfficialAccountPlayback && !env.platformAccountStore.loggedInPlatforms.isEmpty {
                    return [officialResolver] + plugins
                }
                return plugins + [officialResolver]
            }()

            var failed: [Track] = []
            for (idx, track) in tracks.enumerated() {
                if Task.isCancelled { return }
                probeProgressText = "正在实测可播性（\(idx + 1)/\(tracks.count)）..."
                if track.sourceKind == .local || env.downloadManager.isDownloaded(track) {
                    continue
                }
                if TrackSourceMigrator.isTrackSourceUnavailable(track, enabledPluginIds: enabledPlugins, remoteSourceIds: remoteIds) {
                    failed.append(track)
                    continue
                }
                let origin: (any MusicSourceProvider)? = {
                    if let p = env.pluginManager.enabledCatalogProviders().first(where: { $0.sourceId == track.sourceId }) {
                        return p
                    }
                    if let plat = OfficialCatalogProvider.platform(forOfficialSourceId: track.sourceId) {
                        return OfficialCatalogProvider(platform: plat)
                    }
                    return nil
                }()
                let ok = (try? await resolverEngine.resolve(
                    track: track,
                    preferredQuality: .q128k,
                    resolvers: resolvers,
                    originProvider: origin
                )) != nil
                if !ok {
                    failed.append(track)
                }
            }
            guard !Task.isCancelled else { return }
            unavailableTracks = failed
            if failed.isEmpty {
                noticeMessage = "体检完成：全部 \(tracks.count) 首歌曲均可正常解析播放。"
            } else {
                noticeMessage = "体检完成：发现 \(failed.count) 首灰歌/失效曲目，点击「批量匹配替代源」即可跨平台一键修复。"
            }
        }
    }

    private func startBatchSearch() {
        scanTask?.cancel()
        scanTask = Task {
            isScanning = true
            defer { isScanning = false }
            let officialProviders: [any MusicSourceProvider] = PlatformAccountStore.supportedPlatforms.map {
                OfficialCatalogProvider(platform: $0)
            }
            let pluginProviders = env.pluginManager.enabledCatalogProviders().filter { $0.capabilities.contains(.search) }
            let providers = officialProviders + pluginProviders
            let snapshot = unavailableTracks
            var matched: [String: TrackMigrationCandidate] = [:]
            for track in snapshot {
                if Task.isCancelled { return }
                let candidates = await TrackSourceMigrator.findAlternatives(for: track, providers: providers, maxPerProvider: 4)
                if Task.isCancelled { return }
                if let best = candidates.first {
                    matched["\(track.sourceId)::\(track.id)"] = best
                }
            }
            guard !Task.isCancelled else { return }
            bestCandidatesByKey = matched
            noticeMessage = "已为 \(matched.count)/\(snapshot.count) 首失效曲目找到跨平台替代音源。"
        }
    }

    private func autoMigrateHighConfidence() {
        var migrated = 0
        for track in unavailableTracks {
            let key = "\(track.sourceId)::\(track.id)"
            if let match = bestCandidatesByKey[key], match.confidenceScore >= 80 {
                env.migrateTrack(track, to: match.track)
                migrated += 1
            }
        }
        bestCandidatesByKey.removeAll()
        refreshUnavailable()
        noticeMessage = "已自动迁移 \(migrated) 首高匹配度曲目。"
    }
}
