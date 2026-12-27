import MusicCore
import SwiftUI

struct SmartRulePlaylistsSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    var store: SmartRulePlaylistStore? = nil

    @State private var fallbackStore = SmartRulePlaylistStore()
    @State private var activeTab: SheetTab = .rules
    @State private var selectedRuleForPreview: SmartRulePlaylist?
    @State private var showRuleEditor = false
    @State private var editingRule: SmartRulePlaylist?
    @State private var selectedTagFilter: String = "#深夜"
    @State private var customTagInput = ""
    @State private var statusBanner: String?

    enum SheetTab: String, CaseIterable, Identifiable {
        case rules = "智能规则歌单"
        case tags = "自定义标签"
        var id: String { rawValue }
    }

    private var activeStore: SmartRulePlaylistStore {
        store ?? fallbackStore
    }

    private var trackPool: [Track] {
        env.allCuratableTracks
    }

    private var downloadedQualities: [String: AudioQuality] {
        var map: [String: AudioQuality] = [:]
        for rec in env.downloadManager.downloadedRecords {
            map[rec.trackKey] = rec.quality
        }
        return map
    }

    var body: some View {
        NavigationStack {
            ZStack {
                PastelMeshBackground()

                VStack(spacing: 0) {
                    Picker("视图模式", selection: $activeTab) {
                        ForEach(SheetTab.allCases) { tab in
                            Text(tab.rawValue).tag(tab)
                        }
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)

                    if let error = activeStore.lastWriteError {
                        Text(error).font(.caption).foregroundStyle(.red).padding(.horizontal)
                    } else if let statusBanner {
                        HStack {
                            Text(statusBanner)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(AppTheme.accentMint)
                            Spacer()
                            Button("隐藏") { self.statusBanner = nil }
                                .font(.caption2.weight(.semibold))
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .glassCard(cornerRadius: 12)
                        .padding(.horizontal, 16)
                        .padding(.bottom, 6)
                    }

                    if activeTab == .rules {
                        rulesListView
                    } else {
                        tagsManagementView
                    }
                }
            }
            .libraryWriteFeedback(env.libraryStore)
            .navigationTitle("标签与规则智能歌单")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if activeTab == .rules {
                        Button {
                            editingRule = nil
                            showRuleEditor = true
                        } label: {
                            Label("新建规则", systemImage: "plus")
                        }
                    }
                }
            }
            .sheet(isPresented: $showRuleEditor) {
                SmartRuleEditorSheet(
                    existingRule: editingRule,
                    availableTags: availableTagNames
                ) { savedRule in
                    guard activeStore.addRule(savedRule) else { return activeStore.lastWriteError }
                    statusBanner = "已保存规则「\(savedRule.name)」"
                    return nil
                }
            }
            .sheet(item: $selectedRuleForPreview) { rule in
                SmartRulePreviewSheet(
                    rule: rule,
                    tracks: evaluatedTracks(for: rule)
                )
            }
        }
    }

    private var availableTagNames: [String] {
        var seen: Set<String> = []
        var result: [String] = []
        for t in SmartRulePlaylistStore.suggestedTags + activeStore.allTagSummaries().map(\.name) {
            if seen.insert(t.lowercased()).inserted {
                result.append(t)
            }
        }
        return result
    }

    private func evaluatedTracks(for rule: SmartRulePlaylist) -> [Track] {
        _ = activeStore.revision
        return activeStore.evaluate(
            rule,
            tracks: trackPool,
            libraryStore: env.libraryStore,
            curationStore: env.curationStore,
            downloadedQualities: downloadedQualities
        )
    }

    // MARK: - Rules Tab

    private var rulesListView: some View {
        List {
            ForEach(activeStore.rules) { rule in
                let matched = evaluatedTracks(for: rule)
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        Image(systemName: rule.icon)
                            .font(.headline)
                            .foregroundStyle(AppTheme.accentPrimary)
                            .frame(width: 34, height: 34)
                            .background(AppTheme.accentPrimary.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(rule.name)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(AppTheme.textPrimary)
                                GlassBadge(text: rule.matchMode.shortLabel, tint: AppTheme.accentSecondary)
                                if rule.isBuiltIn {
                                    GlassBadge(text: "预设", tint: AppTheme.accentLavender)
                                }
                            }
                            Text("匹配 \(matched.count) 首 · \(rule.sortOrder.displayName)")
                                .font(.caption)
                                .foregroundStyle(AppTheme.textSecondary)
                        }
                        Spacer()
                    }

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(rule.conditions) { cond in
                                Text(cond.summaryText)
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(AppTheme.textSecondary)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(AppTheme.surfacePill, in: Capsule())
                            }
                        }
                    }

                    HStack(spacing: 8) {
                        Button {
                            if !matched.isEmpty {
                                env.playerService.play(tracks: matched, startIndex: 0)
                            }
                        } label: {
                            Label("播放", systemImage: "play.fill")
                                .font(.caption.weight(.semibold))
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(matched.isEmpty)

                        Button {
                            selectedRuleForPreview = rule
                        } label: {
                            Label("查看 (\(matched.count))", systemImage: "list.bullet")
                                .font(.caption.weight(.medium))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        Button {
                            guard !matched.isEmpty else { return }
                            guard env.libraryStore.importPlaylist(name: rule.name, tracks: matched) != nil else { return }
                            statusBanner = "已保存为固定歌单「\(rule.name)」（\(matched.count) 首）"
                        } label: {
                            Label("存为歌单", systemImage: "folder.badge.plus")
                                .font(.caption.weight(.medium))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(matched.isEmpty)

                        Spacer()

                        Button {
                            editingRule = rule
                            showRuleEditor = true
                        } label: {
                            Image(systemName: "slider.horizontal.3")
                                .font(.caption)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(AppTheme.textSecondary)
                    }
                }
                .padding(.vertical, 4)
                .listRowBackground(AppTheme.surfaceRow)
                .swipeActions(edge: .trailing) {
                    Button(role: .destructive) {
                        activeStore.deleteRule(id: rule.id)
                    } label: {
                        Label("删除", systemImage: "trash")
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
    }

    // MARK: - Tags Tab

    private var tagsManagementView: some View {
        let normalizedFilter = SmartRuleEvaluator.normalizeTag(selectedTagFilter) ?? "#深夜"
        let taggedTracks = activeStore.tracks(withTag: normalizedFilter, in: trackPool)

        return List {
            Section {
                HStack(spacing: 8) {
                    TextField("输入新标签（如 #深夜 / #通勤 / #车载）", text: $customTagInput)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button("选用") {
                        if let norm = SmartRuleEvaluator.normalizeTag(customTagInput) {
                            selectedTagFilter = norm
                            customTagInput = ""
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(SmartRuleEvaluator.normalizeTag(customTagInput) == nil)
                }
                .listRowBackground(AppTheme.surfaceRow)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(availableTagNames, id: \.self) { tag in
                            let isSelected = tag.caseInsensitiveCompare(normalizedFilter) == .orderedSame
                            Button {
                                selectedTagFilter = tag
                            } label: {
                                Text(tag)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(isSelected ? .white : AppTheme.textPrimary)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(
                                        isSelected ? AppTheme.accentPrimary : AppTheme.surfacePill,
                                        in: Capsule()
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 2)
                }
                .listRowBackground(AppTheme.surfaceRow)
            } header: {
                Text("选择或创建标签")
            }

            Section {
                if taggedTracks.isEmpty {
                    Text("暂无带有「\(normalizedFilter)」标签的曲目，可在下方曲库中一键打标。")
                        .font(.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                        .listRowBackground(AppTheme.surfaceRow)
                } else {
                    Button {
                        env.playerService.play(tracks: taggedTracks, startIndex: 0)
                    } label: {
                        Label("播放「\(normalizedFilter)」全部 \(taggedTracks.count) 首", systemImage: "play.fill")
                            .font(.subheadline.weight(.semibold))
                    }
                    .listRowBackground(AppTheme.surfaceRowActive)

                    ForEach(Array(taggedTracks.enumerated()), id: \.offset) { idx, track in
                        Button {
                            env.playerService.play(tracks: taggedTracks, startIndex: idx)
                        } label: {
                            TrackRowContent(track: track)
                        }
                        .buttonStyle(.plain)
                        .listRowBackground(AppTheme.surfaceRow)
                        .swipeActions {
                            Button(role: .destructive) {
                                activeStore.removeTag(normalizedFilter, from: track)
                            } label: {
                                Label("移除标签", systemImage: "tag.slash")
                            }
                        }
                    }
                }
            } header: {
                Text("已标记「\(normalizedFilter)」（\(taggedTracks.count) 首）")
            }

            Section {
                ForEach(Array(trackPool.prefix(40).enumerated()), id: \.offset) { _, track in
                    let hasTag = activeStore.tags(for: track).contains {
                        $0.caseInsensitiveCompare(normalizedFilter) == .orderedSame
                    }
                    Button {
                        if hasTag {
                            activeStore.removeTag(normalizedFilter, from: track)
                        } else {
                            activeStore.addTag(normalizedFilter, to: track)
                        }
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: hasTag ? "checkmark.circle.fill" : "plus.circle")
                                .foregroundStyle(hasTag ? AppTheme.accentPrimary : AppTheme.textTertiary)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(track.title)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(AppTheme.textPrimary)
                                    .lineLimit(1)
                                Text(track.artist)
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.textSecondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            let allTags = activeStore.tags(for: track)
                            if !allTags.isEmpty {
                                Text(allTags.prefix(2).joined(separator: " "))
                                    .font(.caption2)
                                    .foregroundStyle(AppTheme.accentPrimary)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(AppTheme.surfaceRow)
                }
            } header: {
                Text("为曲库歌曲快速添加 / 移除「\(normalizedFilter)」")
            }
        }
        .scrollContentBackground(.hidden)
    }
}

// MARK: - Rule Editor Sub-Sheet

private struct SmartRuleEditorSheet: View {
    @Environment(\.dismiss) private var dismiss

    let existingRule: SmartRulePlaylist?
    let availableTags: [String]
    let onSave: (SmartRulePlaylist) -> String?
    @State private var saveError: String?

    @State private var name: String = ""
    @State private var matchMode: SmartRuleMatchMode = .all
    @State private var sortOrder: SmartPlaylistSortOrder = .playCountDesc
    @State private var conditions: [SmartPlaylistCondition] = [
        SmartPlaylistCondition(field: .tag, op: .contains, value: "#深夜")
    ]

    var body: some View {
        NavigationStack {
            ZStack {
                PastelMeshBackground()

                List {
                    if let saveError { Text(saveError).foregroundStyle(.red) }
                    Section("基本信息") {
                        TextField("规则歌单名称（例如：深夜无损循环）", text: $name)
                            .listRowBackground(AppTheme.surfaceRow)

                        Picker("条件组合逻辑", selection: $matchMode) {
                            ForEach(SmartRuleMatchMode.allCases) { mode in
                                Text(mode.displayName).tag(mode)
                            }
                        }
                        .listRowBackground(AppTheme.surfaceRow)

                        Picker("排序方式", selection: $sortOrder) {
                            ForEach(SmartPlaylistSortOrder.allCases) { order in
                                Text(order.displayName).tag(order)
                            }
                        }
                        .listRowBackground(AppTheme.surfaceRow)
                    }

                    Section {
                        ForEach($conditions) { $cond in
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Picker("字段", selection: $cond.field) {
                                        ForEach(SmartRuleField.allCases) { field in
                                            Text(field.displayName).tag(field)
                                        }
                                    }
                                    .labelsHidden()
                                    .onChange(of: cond.field) { _, newField in
                                        if !newField.supportedOperators.contains(cond.op) {
                                            cond.op = newField.defaultOperator
                                        }
                                    }

                                    Picker("操作符", selection: $cond.op) {
                                        ForEach(cond.field.supportedOperators) { op in
                                            Text(op.displayName).tag(op)
                                        }
                                    }
                                    .labelsHidden()
                                }

                                if cond.op != .isTrue && cond.op != .isFalse {
                                    TextField(cond.field.placeholder, text: $cond.value)
                                        .textInputAutocapitalization(.never)
                                        .autocorrectionDisabled()
                                }

                                if cond.field == .tag && !availableTags.isEmpty {
                                    ScrollView(.horizontal, showsIndicators: false) {
                                        HStack(spacing: 6) {
                                            ForEach(availableTags.prefix(8), id: \.self) { tag in
                                                Button(tag) { cond.value = tag }
                                                    .font(.caption2.weight(.medium))
                                                    .padding(.horizontal, 8)
                                                    .padding(.vertical, 4)
                                                    .background(AppTheme.surfacePill, in: Capsule())
                                                    .buttonStyle(.plain)
                                            }
                                        }
                                    }
                                }
                            }
                            .padding(.vertical, 4)
                            .listRowBackground(AppTheme.surfaceRow)
                        }
                        .onDelete { offsets in
                            conditions.remove(atOffsets: offsets)
                        }

                        Button {
                            conditions.append(
                                SmartPlaylistCondition(field: .format, op: .equals, value: "lossless")
                            )
                        } label: {
                            Label("添加条件", systemImage: "plus.circle.fill")
                        }
                        .listRowBackground(AppTheme.surfaceRow)
                    } header: {
                        Text("过滤条件（\(conditions.count) 项）")
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .navigationTitle(existingRule == nil ? "新建规则歌单" : "编辑规则歌单")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
                        let rule = SmartRulePlaylist(
                            id: existingRule?.id ?? UUID().uuidString,
                            name: cleanName.isEmpty ? "自定义智能歌单" : cleanName,
                            icon: existingRule?.icon ?? "sparkles.rectangle.stack",
                            matchMode: matchMode,
                            conditions: conditions,
                            sortOrder: sortOrder,
                            limit: existingRule?.limit,
                            isBuiltIn: existingRule?.isBuiltIn ?? false,
                            createdAt: existingRule?.createdAt ?? Date(),
                            updatedAt: Date()
                        )
                        saveError = onSave(rule)
                        if saveError == nil { dismiss() }
                    }
                    .disabled(conditions.isEmpty)
                }
            }
            .onAppear {
                if let existingRule {
                    name = existingRule.name
                    matchMode = existingRule.matchMode
                    sortOrder = existingRule.sortOrder
                    conditions = existingRule.conditions
                }
            }
        }
    }
}

// MARK: - Preview Sub-Sheet

private struct SmartRulePreviewSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    let rule: SmartRulePlaylist
    let tracks: [Track]

    var body: some View {
        NavigationStack {
            ZStack {
                PastelMeshBackground()

                List {
                    if tracks.isEmpty {
                        ContentUnavailableView(
                            "暂无匹配曲目",
                            systemImage: "music.note.list",
                            description: Text("尝试调整规则条件或为更多曲目添加标签。")
                        )
                        .listRowBackground(Color.clear)
                    } else {
                        Section {
                            Button {
                                env.playerService.play(tracks: tracks, startIndex: 0)
                            } label: {
                                Label("播放全部 \(tracks.count) 首", systemImage: "play.fill")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                            .listRowBackground(Color.clear)
                        }

                        Section("匹配结果（\(tracks.count) 首）") {
                            ForEach(Array(tracks.enumerated()), id: \.offset) { idx, track in
                                Button {
                                    env.playerService.play(tracks: tracks, startIndex: idx)
                                } label: {
                                    TrackRowContent(track: track)
                                }
                                .buttonStyle(.plain)
                                .listRowBackground(AppTheme.surfaceRow)
                            }
                        }
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .navigationTitle(rule.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }
}
