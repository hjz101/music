import MusicCore
import SwiftUI

/// Embedded inside `TrackInspectorSheet`: 1-5 star rating, custom tags, and shuffle skip blacklist toggles.
struct TrackCurationSection: View {
    @Environment(AppEnvironment.self) private var env
    let track: Track

    @State private var newTagText = ""

    var body: some View {
        let _ = env.curationStore.revision
        let currentRating = env.curationStore.rating(for: track)
        let currentTags = env.curationStore.tags(for: track)
        let suggestedTags = env.curationStore.allTagSummaries
            .map(\.name)
            .filter { suggestion in
                !currentTags.contains(where: { $0.caseInsensitiveCompare(suggestion) == .orderedSame })
            }
            .prefix(8)
        let primaryArtist = EntityDetailAggregator.primaryArtistName(from: track.artist)
        let isTrackSkipped = env.curationStore.isTrackSkippedInShuffle(track)
        let isArtistSkipped = EntityDetailAggregator.isMeaningfulName(primaryArtist)
            && env.curationStore.isArtistSkippedInShuffle(primaryArtist)

        Section("评分与自定义标签") {
            if let error = env.curationStore.lastWriteError { Text(error).foregroundStyle(.red) }
            HStack(spacing: 8) {
                Text("星级评分")
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.textSecondary)
                Spacer()
                HStack(spacing: 6) {
                    ForEach(1...5, id: \.self) { star in
                        Button {
                            let next = (currentRating == star) ? 0 : star
                            env.curationStore.setRating(next, for: track)
                        } label: {
                            Image(systemName: star <= currentRating ? "star.fill" : "star")
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundStyle(star <= currentRating ? Color.orange : AppTheme.textTertiary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(star)星")
                    }
                }
            }
            .listRowBackground(AppTheme.surfaceRow)

            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    TextField("添加标签（如 跑步、深夜、ACG）", text: $newTagText)
                        .textFieldStyle(.plain)
                        .font(.subheadline)
                        .submitLabel(.done)
                        .onSubmit(addEnteredTag)
                    Button("添加", action: addEnteredTag)
                        .font(.caption.weight(.semibold))
                        .buttonStyle(.borderedProminent)
                        .tint(AppTheme.accentPrimary)
                        .disabled(newTagText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                if !currentTags.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(currentTags, id: \.self) { tag in
                                HStack(spacing: 4) {
                                    Text("#\(tag)")
                                        .font(.caption.weight(.semibold))
                                    Button {
                                        env.curationStore.removeTag(tag, from: track)
                                    } label: {
                                        Image(systemName: "xmark.circle.fill")
                                            .font(.caption2)
                                    }
                                    .buttonStyle(.plain)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(AppTheme.accentPrimary.opacity(0.14), in: Capsule())
                                .foregroundStyle(AppTheme.accentPrimary)
                            }
                        }
                    }
                }

                if !suggestedTags.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            Text("常用:")
                                .font(.caption2)
                                .foregroundStyle(AppTheme.textTertiary)
                            ForEach(Array(suggestedTags), id: \.self) { tag in
                                Button {
                                    env.curationStore.addTag(tag, to: track)
                                } label: {
                                    Text("+ \(tag)")
                                        .font(.caption2.weight(.medium))
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .background(AppTheme.surfaceRowActive, in: Capsule())
                                        .foregroundStyle(AppTheme.textSecondary)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
            .padding(.vertical, 4)
            .listRowBackground(AppTheme.surfaceRow)

            Toggle(isOn: Binding(
                get: { isTrackSkipped },
                set: { env.curationStore.setTrackSkippedInShuffle($0, for: track) }
            )) {
                Label("随机播放时跳过此曲", systemImage: "shuffle.circle")
                    .font(.subheadline)
            }
            .tint(AppTheme.accentPrimary)
            .listRowBackground(AppTheme.surfaceRow)

            if EntityDetailAggregator.isMeaningfulName(primaryArtist) {
                Toggle(isOn: Binding(
                    get: { isArtistSkipped },
                    set: { env.curationStore.setArtistSkippedInShuffle($0, artist: primaryArtist) }
                )) {
                    Label("随机播放时跳过歌手「\(primaryArtist)」", systemImage: "person.slash")
                        .font(.subheadline)
                }
                .tint(AppTheme.accentPrimary)
                .listRowBackground(AppTheme.surfaceRow)
            }
        }
    }

    private func addEnteredTag() {
        let parts = newTagText
            .split(whereSeparator: { $0 == "," || $0 == "，" || $0 == "#" })
            .map(String.init)
        var addedAny = false
        for part in parts {
            if env.curationStore.addTag(part, to: track) {
                addedAny = true
            }
        }
        if addedAny {
            newTagText = ""
        }
    }
}

/// Tag intersection + star rating filter view with queue launch, save-as-playlist, and blacklist management.
struct TagFilterLibraryView: View {
    @Environment(AppEnvironment.self) private var env

    @State private var selectedTags: [String] = []
    @State private var minRating: Int = 0
    @State private var showSavePlaylistAlert = false
    @State private var newPlaylistName = ""
    @State private var noticeMessage: String?
    @State private var renamingTag: String?
    @State private var renameDraft = ""
    @State private var showBlacklistSheet = false
    @State private var cachedPool: [Track] = []

    var body: some View {
        let _ = env.curationStore.revision
        let summaries = env.curationStore.allTagSummaries
        let filteredTracks = computeFilteredTracks(pool: cachedPool)

        ZStack {
            PastelMeshBackground(artworkURL: env.playerService.currentTrack?.artworkURL, artworkOpacity: 0.14)

            List {
                if let error = env.curationStore.lastWriteError {
                    Text(error).foregroundStyle(.red).padding()
                } else if let noticeMessage {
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

                Section("星级筛选") {
                    Picker("最低评分", selection: $minRating) {
                        Text("全部").tag(0)
                        Text("3★+").tag(3)
                        Text("4★+").tag(4)
                        Text("5★").tag(5)
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(AppTheme.surfaceRow)
                }

                Section("标签交集筛选（多选取交集，长按可重命名/删除）") {
                    if summaries.isEmpty {
                        Text("暂无自定义标签。在任意歌曲的「歌曲详情」中可添加标签与星级评分。")
                            .font(.caption)
                            .foregroundStyle(AppTheme.textSecondary)
                            .listRowBackground(AppTheme.surfaceRow)
                    } else {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(summaries) { summary in
                                    let isSelected = selectedTags.contains { $0.caseInsensitiveCompare(summary.name) == .orderedSame }
                                    Button {
                                        toggleTag(summary.name)
                                    } label: {
                                        HStack(spacing: 4) {
                                            Text("#\(summary.name)")
                                            Text("\(summary.count)")
                                                .font(.caption2.monospacedDigit())
                                                .opacity(0.75)
                                        }
                                        .font(.caption.weight(.semibold))
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 7)
                                        .background(
                                            isSelected ? AppTheme.accentPrimary : AppTheme.surfaceRowActive,
                                            in: Capsule()
                                        )
                                        .foregroundStyle(isSelected ? Color.white : AppTheme.textPrimary)
                                    }
                                    .buttonStyle(.plain)
                                    .contextMenu {
                                        Button {
                                            renamingTag = summary.name
                                            renameDraft = summary.name
                                        } label: {
                                            Label("重命名标签", systemImage: "pencil")
                                        }
                                        Button(role: .destructive) {
                                            let count = env.curationStore.deleteTag(summary.name)
                                            selectedTags.removeAll { $0.caseInsensitiveCompare(summary.name) == .orderedSame }
                                            noticeMessage = "已从 \(count) 首歌曲移除标签 #\(summary.name)"
                                        } label: {
                                            Label("删除标签", systemImage: "trash")
                                        }
                                    }
                                }
                            }
                            .padding(.vertical, 4)
                        }
                        .listRowBackground(AppTheme.surfaceRow)
                    }
                }

                Section("匹配结果（\(filteredTracks.count) 首）") {
                    if !filteredTracks.isEmpty {
                        HStack(spacing: 12) {
                            Button {
                                env.playerService.play(tracks: filteredTracks, startIndex: 0)
                            } label: {
                                Label("播放全部", systemImage: "play.fill")
                                    .font(.subheadline.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(AppTheme.accentPrimary)

                            Button {
                                newPlaylistName = defaultFilteredPlaylistName()
                                showSavePlaylistAlert = true
                            } label: {
                                Label("存为歌单", systemImage: "text.badge.plus")
                                    .font(.subheadline.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                        }
                        .listRowBackground(Color.clear)
                    }

                    if filteredTracks.isEmpty {
                        ContentUnavailableView(
                            selectedTags.isEmpty && minRating == 0 ? "请选择标签或星级" : "无匹配歌曲",
                            systemImage: "tag",
                            description: Text(selectedTags.isEmpty && minRating == 0
                                ? "点击上方标签或星级即可即时筛选并一键建队列"
                                : "尝试减少同时选中的标签或降低星级门槛")
                        )
                        .listRowBackground(Color.clear)
                    } else {
                        ForEach(filteredTracks, id: \.self) { track in
                            Button {
                                if let idx = filteredTracks.firstIndex(of: track) {
                                    env.playerService.play(tracks: filteredTracks, startIndex: idx)
                                }
                            } label: {
                                HStack(spacing: 8) {
                                    TrackRowContent(
                                        track: track,
                                        isPlaying: env.playerService.currentTrack?.id == track.id
                                            && env.playerService.currentTrack?.sourceId == track.sourceId,
                                        isDownloaded: env.downloadManager.isDownloaded(track)
                                    )
                                    let stars = env.curationStore.rating(for: track)
                                    if stars > 0 {
                                        Text("\(stars)★")
                                            .font(.caption2.weight(.bold).monospacedDigit())
                                            .foregroundStyle(.orange)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                            .listRowBackground(AppTheme.surfaceRow)
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
        }
        .libraryWriteFeedback(env.libraryStore)
        .navigationTitle("标签与评分")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            cachedPool = env.allCuratableTracks
        }
        .onChange(of: env.curationStore.revision) { _, _ in
            cachedPool = env.allCuratableTracks
        }
        .onChange(of: env.libraryStore.favorites.count) { _, _ in
            cachedPool = env.allCuratableTracks
        }
        .onChange(of: env.libraryStore.playlists.count) { _, _ in
            cachedPool = env.allCuratableTracks
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showBlacklistSheet = true
                } label: {
                    Label("随机黑名单", systemImage: "hand.raised.slash")
                }
            }
        }
        .alert("保存筛选结果为歌单", isPresented: $showSavePlaylistAlert) {
            TextField("歌单名称", text: $newPlaylistName)
            Button("取消", role: .cancel) {}
            Button("保存") {
                let name = newPlaylistName.trimmingCharacters(in: .whitespacesAndNewlines)
                let finalName = name.isEmpty ? defaultFilteredPlaylistName() : name
                guard env.libraryStore.importPlaylist(name: finalName, tracks: filteredTracks) != nil else { return }
                noticeMessage = "已创建歌单「\(finalName)」（\(filteredTracks.count) 首）"
            }
        }
        .alert("重命名标签", isPresented: Binding(
            get: { renamingTag != nil },
            set: { if !$0 { renamingTag = nil } }
        )) {
            TextField("新标签名", text: $renameDraft)
            Button("取消", role: .cancel) { renamingTag = nil }
            Button("确定") {
                if let oldTag = renamingTag {
                    let count = env.curationStore.renameTag(from: oldTag, to: renameDraft)
                    if let clean = TrackCurationStore.normalizeTag(renameDraft), count > 0 {
                        selectedTags = selectedTags.map {
                            $0.caseInsensitiveCompare(oldTag) == .orderedSame ? clean : $0
                        }
                        noticeMessage = "已将 #\(oldTag) 重命名为 #\(clean)（\(count) 首）"
                    }
                }
                renamingTag = nil
            }
        }
        .sheet(isPresented: $showBlacklistSheet) {
            ShuffleBlacklistSheet()
                .environment(env)
                .preferredColorScheme(env.appearanceMode.colorScheme)
        }
    }

    private func toggleTag(_ name: String) {
        if let idx = selectedTags.firstIndex(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) {
            selectedTags.remove(at: idx)
        } else {
            selectedTags.append(name)
        }
    }

    private func computeFilteredTracks(pool: [Track]) -> [Track] {
        guard !selectedTags.isEmpty || minRating > 0 else { return [] }
        var result: [Track]
        if !selectedTags.isEmpty {
            result = env.curationStore.tracksMatchingAllTags(selectedTags, in: pool)
        } else {
            result = pool
        }
        if minRating > 0 {
            result = env.curationStore.tracks(withMinRating: minRating, in: result)
        }
        return result
    }

    private func defaultFilteredPlaylistName() -> String {
        var parts: [String] = []
        if !selectedTags.isEmpty {
            parts.append(selectedTags.map { "#\($0)" }.joined(separator: " "))
        }
        if minRating > 0 {
            parts.append("\(minRating)星以上")
        }
        return parts.isEmpty ? "标签筛选歌单" : parts.joined(separator: " · ")
    }
}

struct ShuffleBlacklistSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    @State private var newArtist = ""

    var body: some View {
        let _ = env.curationStore.revision
        let poolByKey = Dictionary(
            env.allCuratableTracks.map { (TrackCurationStore.trackKey($0), $0) },
            uniquingKeysWith: { first, _ in first }
        )
        let skippedKeys = env.curationStore.skippedTrackKeys.sorted()
        let skippedArtists = env.curationStore.skippedArtists

        NavigationStack {
            ZStack {
                PastelMeshBackground(artworkURL: env.playerService.currentTrack?.artworkURL, artworkOpacity: 0.14)
                List {
                    Section("随机跳过歌手（\(skippedArtists.count)）") {
                        HStack(spacing: 8) {
                            TextField("输入歌手名加入黑名单", text: $newArtist)
                                .textFieldStyle(.plain)
                                .font(.subheadline)
                            Button("添加") {
                                env.curationStore.setArtistSkippedInShuffle(true, artist: newArtist)
                                newArtist = ""
                            }
                            .font(.caption.weight(.semibold))
                            .disabled(newArtist.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                        .listRowBackground(AppTheme.surfaceRow)

                        if skippedArtists.isEmpty {
                            Text("暂无被跳过的歌手")
                                .font(.caption)
                                .foregroundStyle(AppTheme.textSecondary)
                                .listRowBackground(AppTheme.surfaceRow)
                        } else {
                            ForEach(skippedArtists, id: \.self) { artist in
                                HStack {
                                    Text(artist)
                                        .font(.subheadline)
                                    Spacer()
                                    Button("移除", role: .destructive) {
                                        env.curationStore.setArtistSkippedInShuffle(false, artist: artist)
                                    }
                                    .font(.caption)
                                }
                                .listRowBackground(AppTheme.surfaceRow)
                            }
                        }
                    }

                    Section("随机跳过单曲（\(skippedKeys.count)）") {
                        if skippedKeys.isEmpty {
                            Text("暂无被跳过的单曲。可在任意歌曲详情页开启「随机播放时跳过此曲」。")
                                .font(.caption)
                                .foregroundStyle(AppTheme.textSecondary)
                                .listRowBackground(AppTheme.surfaceRow)
                        } else {
                            ForEach(skippedKeys, id: \.self) { key in
                                HStack {
                                    if let track = poolByKey[key] {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(track.title)
                                                .font(.subheadline.weight(.medium))
                                            Text(track.artist)
                                                .font(.caption)
                                                .foregroundStyle(AppTheme.textSecondary)
                                        }
                                    } else {
                                        Text(key)
                                            .font(.caption.monospaced())
                                            .foregroundStyle(AppTheme.textSecondary)
                                    }
                                    Spacer()
                                    Button("移除", role: .destructive) {
                                        env.curationStore.removeSkippedTrackKey(key)
                                    }
                                    .font(.caption)
                                }
                                .listRowBackground(AppTheme.surfaceRow)
                            }
                        }
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .safeAreaInset(edge: .top) {
                if let error = env.curationStore.lastWriteError { Text(error).foregroundStyle(.red).padding() }
            }
            .navigationTitle("随机跳过黑名单")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
