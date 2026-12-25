import MusicCore
import SwiftUI

struct PlaylistFoldersSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    var folderStore: PlaylistFolderStore = .shared

    @State private var showEditor = false
    @State private var editingFolder: PlaylistFolder?
    @State private var selectedFolderId: String?
    @State private var statusBanner: String?

    private var playlistsById: [String: UserPlaylistRecord] {
        Dictionary(uniqueKeysWithValues: env.libraryStore.playlists.map { ($0.playlistId, $0) })
    }

    private var unassignedPlaylists: [UserPlaylistRecord] {
        env.libraryStore.playlists.filter { folderStore.folder(containingPlaylistId: $0.playlistId) == nil }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                PastelMeshBackground()

                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 16) {
                        if let statusBanner {
                            HStack(spacing: 8) {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(AppTheme.accentMint)
                                Text(statusBanner)
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(AppTheme.textPrimary)
                                Spacer()
                                Button("隐藏") { self.statusBanner = nil }
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(AppTheme.textSecondary)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .glassCard(cornerRadius: 14, fillOpacity: 0.68)
                        }

                        if folderStore.folders.isEmpty {
                            emptyFoldersCard
                        } else {
                            foldersSection
                        }

                        if !unassignedPlaylists.isEmpty {
                            unassignedSection
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                }
            }
            .navigationTitle("歌单文件夹")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        editingFolder = nil
                        showEditor = true
                    } label: {
                        Label("新建文件夹", systemImage: "folder.badge.plus")
                    }
                }
            }
            .sheet(isPresented: $showEditor) {
                PlaylistFolderEditorSheet(
                    existingFolder: editingFolder,
                    allPlaylists: env.libraryStore.playlists,
                    folderStore: folderStore
                ) { message in
                    statusBanner = message
                }
            }
            .navigationDestination(item: $selectedFolderId) { folderId in
                PlaylistFolderDetailView(
                    folderId: folderId,
                    folderStore: folderStore
                )
            }
        }
    }

    private var emptyFoldersCard: some View {
        VStack(spacing: 12) {
            Image(systemName: "folder.badge.plus")
                .font(.system(size: 34, weight: .medium))
                .foregroundStyle(AppTheme.accentPrimary)
            Text("还没有歌单文件夹")
                .font(.headline)
                .foregroundStyle(AppTheme.textPrimary)
            Text("按场景、心情或曲风把多个自建歌单整理进文件夹，支持一键联播整个文件夹。")
                .font(.caption)
                .foregroundStyle(AppTheme.textSecondary)
                .multilineTextAlignment(.center)

            Button {
                editingFolder = nil
                showEditor = true
            } label: {
                Label("创建第一个文件夹", systemImage: "plus")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 18)
                    .padding(.vertical, 10)
            }
            .buttonStyle(.borderedProminent)
            .tint(AppTheme.accentPrimary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 32)
        .padding(.horizontal, 20)
        .glassCard(cornerRadius: 20, fillOpacity: 0.65)
    }

    private var foldersSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("我的文件夹（\(folderStore.folders.count)）")
                .font(.caption.weight(.semibold))
                .foregroundStyle(AppTheme.textSecondary)
                .padding(.horizontal, 4)

            ForEach(Array(folderStore.folders.enumerated()), id: \.element.id) { index, folder in
                folderCard(folder, index: index)
            }
        }
    }

    private func folderCard(_ folder: PlaylistFolder, index: Int) -> some View {
        let accent = folderColor(fromHex: folder.accentHex)
        let matchedPlaylists = folder.playlistIds.compactMap { playlistsById[$0] }
        let tracks = folderStore.aggregatedTracks(forFolderId: folder.id, playlists: env.libraryStore.playlists)

        return VStack(alignment: .leading, spacing: 12) {
            Button {
                selectedFolderId = folder.id
            } label: {
                HStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(accent.opacity(0.20))
                            .frame(width: 46, height: 46)
                        Image(systemName: folder.icon)
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(accent)
                    }

                    VStack(alignment: .leading, spacing: 3) {
                        Text(folder.name)
                            .font(.headline)
                            .foregroundStyle(AppTheme.textPrimary)
                        Text("\(matchedPlaylists.count) 个歌单 · \(tracks.count) 首去重曲目")
                            .font(.caption)
                            .foregroundStyle(AppTheme.textSecondary)
                    }

                    Spacer()

                    Menu {
                        Button {
                            editingFolder = folder
                            showEditor = true
                        } label: {
                            Label("编辑文件夹", systemImage: "pencil")
                        }

                        if index > 0 {
                            Button {
                                folderStore.moveFolder(id: folder.id, toIndex: index - 1)
                            } label: {
                                Label("上移", systemImage: "arrow.up")
                            }
                        }

                        if index < folderStore.folders.count - 1 {
                            Button {
                                folderStore.moveFolder(id: folder.id, toIndex: index + 1)
                            } label: {
                                Label("下移", systemImage: "arrow.down")
                            }
                        }

                        Divider()

                        Button(role: .destructive) {
                            folderStore.deleteFolder(id: folder.id)
                            statusBanner = "已删除文件夹「\(folder.name)」（原歌单已保留）"
                        } label: {
                            Label("删除文件夹", systemImage: "trash")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .font(.title3)
                            .foregroundStyle(AppTheme.textSecondary)
                    }
                    .buttonStyle(.plain)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            HStack(spacing: 10) {
                Button {
                    playFolder(tracks: tracks, shuffled: false, folderName: folder.name)
                } label: {
                    Label("播放整个文件夹", systemImage: "play.fill")
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                }
                .buttonStyle(.borderedProminent)
                .tint(accent)
                .disabled(tracks.isEmpty)

                Button {
                    playFolder(tracks: tracks, shuffled: true, folderName: folder.name)
                } label: {
                    Label("随机联播文件夹", systemImage: "shuffle")
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                }
                .buttonStyle(.bordered)
                .tint(accent)
                .disabled(tracks.isEmpty)
            }
        }
        .padding(14)
        .glassCard(cornerRadius: 20, fillOpacity: 0.66, tint: accent.opacity(0.05))
    }

    private var unassignedSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("未归类歌单（\(unassignedPlaylists.count)）")
                .font(.caption.weight(.semibold))
                .foregroundStyle(AppTheme.textSecondary)
                .padding(.horizontal, 4)

            VStack(spacing: 0) {
                ForEach(Array(unassignedPlaylists.enumerated()), id: \.element.playlistId) { idx, playlist in
                    let tracks = playlist.decodedTracks()
                    HStack(spacing: 12) {
                        ArtworkView(
                            url: tracks.first?.artworkURL,
                            seed: playlist.name,
                            cornerRadius: 10,
                            icon: "music.note.list",
                            iconSize: 16
                        )
                        .frame(width: 42, height: 42)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(playlist.name)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(AppTheme.textPrimary)
                            Text("\(tracks.count) 首歌曲")
                                .font(.caption)
                                .foregroundStyle(AppTheme.textSecondary)
                        }

                        Spacer()

                        if !folderStore.folders.isEmpty {
                            Menu {
                                ForEach(folderStore.folders) { folder in
                                    Button {
                                        folderStore.addPlaylist(playlist.playlistId, toFolder: folder.id)
                                        statusBanner = "已将「\(playlist.name)」移入「\(folder.name)」"
                                    } label: {
                                        Label(folder.name, systemImage: folder.icon)
                                    }
                                }
                            } label: {
                                Label("归类", systemImage: "folder.badge.plus")
                                    .font(.caption.weight(.semibold))
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)

                    if idx < unassignedPlaylists.count - 1 {
                        Divider().opacity(0.25).padding(.leading, 66)
                    }
                }
            }
            .glassCard(cornerRadius: 18, fillOpacity: 0.62)
        }
    }

    private func playFolder(tracks: [Track], shuffled: Bool, folderName: String) {
        guard !tracks.isEmpty else { return }
        if shuffled {
            env.playerService.playMode = .shuffle
            env.playerService.play(tracks: tracks.shuffled(), startIndex: 0)
            statusBanner = "正在随机联播「\(folderName)」（\(tracks.count) 首）"
        } else {
            env.playerService.play(tracks: tracks, startIndex: 0)
            statusBanner = "正在播放「\(folderName)」（\(tracks.count) 首）"
        }
    }
}

// MARK: - Folder Detail View

private struct PlaylistFolderDetailView: View {
    @Environment(AppEnvironment.self) private var env

    let folderId: String
    var folderStore: PlaylistFolderStore

    @State private var showAssignSheet = false

    private var folder: PlaylistFolder? {
        folderStore.folders.first { $0.id == folderId }
    }

    private var assignedPlaylists: [UserPlaylistRecord] {
        guard let folder else { return [] }
        let byId = Dictionary(uniqueKeysWithValues: env.libraryStore.playlists.map { ($0.playlistId, $0) })
        return folder.playlistIds.compactMap { byId[$0] }
    }

    private var aggregatedTracks: [Track] {
        folderStore.aggregatedTracks(forFolderId: folderId, playlists: env.libraryStore.playlists)
    }

    var body: some View {
        ZStack {
            PastelMeshBackground()

            if let folder {
                let accent = folderColor(fromHex: folder.accentHex)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 16) {
                        VStack(spacing: 12) {
                            ZStack {
                                Circle()
                                    .fill(accent.opacity(0.22))
                                    .frame(width: 64, height: 64)
                                Image(systemName: folder.icon)
                                    .font(.system(size: 28, weight: .semibold))
                                    .foregroundStyle(accent)
                            }

                            Text(folder.name)
                                .font(.title3.weight(.bold))
                                .foregroundStyle(AppTheme.textPrimary)

                            Text("\(assignedPlaylists.count) 个歌单 · 共 \(aggregatedTracks.count) 首去重曲目")
                                .font(.caption)
                                .foregroundStyle(AppTheme.textSecondary)

                            HStack(spacing: 10) {
                                Button {
                                    guard !aggregatedTracks.isEmpty else { return }
                                    env.playerService.play(tracks: aggregatedTracks, startIndex: 0)
                                } label: {
                                    Label("播放整个文件夹", systemImage: "play.fill")
                                        .font(.subheadline.weight(.semibold))
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 8)
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(accent)
                                .disabled(aggregatedTracks.isEmpty)

                                Button {
                                    guard !aggregatedTracks.isEmpty else { return }
                                    env.playerService.playMode = .shuffle
                                    env.playerService.play(tracks: aggregatedTracks.shuffled(), startIndex: 0)
                                } label: {
                                    Label("随机联播文件夹", systemImage: "shuffle")
                                        .font(.subheadline.weight(.semibold))
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 8)
                                }
                                .buttonStyle(.bordered)
                                .tint(accent)
                                .disabled(aggregatedTracks.isEmpty)
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .padding(18)
                        .glassCard(cornerRadius: 22, fillOpacity: 0.68, tint: accent.opacity(0.06))

                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text("文件夹内歌单")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(AppTheme.textSecondary)
                                Spacer()
                                Button {
                                    showAssignSheet = true
                                } label: {
                                    Label("分配歌单", systemImage: "plus.circle.fill")
                                        .font(.caption.weight(.semibold))
                                }
                            }
                            .padding(.horizontal, 4)

                            if assignedPlaylists.isEmpty {
                                VStack(spacing: 8) {
                                    Text("暂无歌单")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(AppTheme.textPrimary)
                                    Text("点击右上角「分配歌单」将已有歌单加入此文件夹。")
                                        .font(.caption)
                                        .foregroundStyle(AppTheme.textSecondary)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 28)
                                .glassCard(cornerRadius: 18, fillOpacity: 0.6)
                            } else {
                                VStack(spacing: 0) {
                                    ForEach(Array(assignedPlaylists.enumerated()), id: \.element.playlistId) { idx, playlist in
                                        let tracks = playlist.decodedTracks()
                                        HStack(spacing: 12) {
                                            ArtworkView(
                                                url: tracks.first?.artworkURL,
                                                seed: playlist.name,
                                                cornerRadius: 10,
                                                icon: "music.note.list",
                                                iconSize: 16
                                            )
                                            .frame(width: 44, height: 44)

                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(playlist.name)
                                                    .font(.subheadline.weight(.semibold))
                                                    .foregroundStyle(AppTheme.textPrimary)
                                                Text("\(tracks.count) 首歌曲")
                                                    .font(.caption)
                                                    .foregroundStyle(AppTheme.textSecondary)
                                            }

                                            Spacer()

                                            Button {
                                                if !tracks.isEmpty {
                                                    env.playerService.play(tracks: tracks, startIndex: 0)
                                                }
                                            } label: {
                                                Image(systemName: "play.circle.fill")
                                                    .font(.title3)
                                                    .foregroundStyle(accent)
                                            }
                                            .buttonStyle(.plain)
                                            .disabled(tracks.isEmpty)

                                            Button {
                                                folderStore.removePlaylist(playlist.playlistId, fromFolder: folder.id)
                                            } label: {
                                                Image(systemName: "minus.circle")
                                                    .font(.body)
                                                    .foregroundStyle(AppTheme.textTertiary)
                                            }
                                            .buttonStyle(.plain)
                                        }
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 10)

                                        if idx < assignedPlaylists.count - 1 {
                                            Divider().opacity(0.25).padding(.leading, 68)
                                        }
                                    }
                                }
                                .glassCard(cornerRadius: 18, fillOpacity: 0.64)
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                }
                .navigationTitle(folder.name)
                .navigationBarTitleDisplayMode(.inline)
                .sheet(isPresented: $showAssignSheet) {
                    PlaylistFolderAssignSheet(
                        folderId: folder.id,
                        folderName: folder.name,
                        allPlaylists: env.libraryStore.playlists,
                        folderStore: folderStore
                    )
                }
            } else {
                Text("文件夹不存在")
                    .foregroundStyle(AppTheme.textSecondary)
            }
        }
    }
}

// MARK: - Folder Editor & Assign Sheets

private struct PlaylistFolderEditorSheet: View {
    @Environment(\.dismiss) private var dismiss

    let existingFolder: PlaylistFolder?
    let allPlaylists: [UserPlaylistRecord]
    var folderStore: PlaylistFolderStore
    let onSaved: (String) -> Void

    @State private var name: String = ""
    @State private var icon: String = "folder.fill"
    @State private var accentHex: String = "#737AF5"
    @State private var selectedPlaylistIds: Set<String> = []

    var body: some View {
        NavigationStack {
            ZStack {
                PastelMeshBackground()

                Form {
                    Section("文件夹名称") {
                        TextField("例如：深夜独处 / 跑步燃脂 / 无损收藏", text: $name)
                    }

                    Section("图标") {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 44))], spacing: 10) {
                            ForEach(PlaylistFolderStore.suggestedIcons, id: \.self) { symbol in
                                Button {
                                    icon = symbol
                                } label: {
                                    ZStack {
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .fill(icon == symbol ? folderColor(fromHex: accentHex).opacity(0.24) : AppTheme.surfaceSubtle)
                                            .frame(width: 44, height: 44)
                                        Image(systemName: symbol)
                                            .font(.system(size: 18, weight: .semibold))
                                            .foregroundStyle(icon == symbol ? folderColor(fromHex: accentHex) : AppTheme.textSecondary)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 4)
                    }

                    Section("主题色") {
                        HStack(spacing: 12) {
                            ForEach(PlaylistFolderStore.suggestedAccentHexes, id: \.self) { hex in
                                Button {
                                    accentHex = hex
                                } label: {
                                    Circle()
                                        .fill(folderColor(fromHex: hex))
                                        .frame(width: 28, height: 28)
                                        .overlay {
                                            if accentHex.uppercased() == hex.uppercased() {
                                                Image(systemName: "checkmark")
                                                    .font(.caption2.weight(.bold))
                                                    .foregroundStyle(.white)
                                            }
                                        }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 4)
                    }

                    if !allPlaylists.isEmpty {
                        Section("包含歌单") {
                            ForEach(allPlaylists, id: \.playlistId) { playlist in
                                let isSelected = selectedPlaylistIds.contains(playlist.playlistId)
                                Button {
                                    if isSelected {
                                        selectedPlaylistIds.remove(playlist.playlistId)
                                    } else {
                                        selectedPlaylistIds.insert(playlist.playlistId)
                                    }
                                } label: {
                                    HStack {
                                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                            .foregroundStyle(isSelected ? folderColor(fromHex: accentHex) : AppTheme.textTertiary)
                                        Text(playlist.name)
                                            .foregroundStyle(AppTheme.textPrimary)
                                        Spacer()
                                        Text("\(playlist.decodedTracks().count) 首")
                                            .font(.caption)
                                            .foregroundStyle(AppTheme.textSecondary)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .navigationTitle(existingFolder == nil ? "新建歌单文件夹" : "编辑歌单文件夹")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        saveFolder()
                    }
                    .fontWeight(.semibold)
                }
            }
            .onAppear {
                if let existingFolder {
                    name = existingFolder.name
                    icon = existingFolder.icon
                    accentHex = existingFolder.accentHex
                    selectedPlaylistIds = Set(existingFolder.playlistIds)
                }
            }
        }
    }

    private func saveFolder() {
        let orderedSelection = allPlaylists
            .map(\.playlistId)
            .filter { selectedPlaylistIds.contains($0) }

        if let existingFolder {
            folderStore.updateFolder(id: existingFolder.id, name: name, icon: icon, accentHex: accentHex)
            for pid in existingFolder.playlistIds where !selectedPlaylistIds.contains(pid) {
                folderStore.removePlaylist(pid, fromFolder: existingFolder.id)
            }
            for pid in orderedSelection {
                folderStore.addPlaylist(pid, toFolder: existingFolder.id)
            }
            onSaved("已更新文件夹「\(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? existingFolder.name : name)」")
        } else {
            let created = folderStore.createFolder(
                name: name,
                icon: icon,
                accentHex: accentHex,
                playlistIds: orderedSelection
            )
            onSaved("已创建文件夹「\(created.name)」")
        }
        dismiss()
    }
}

private struct PlaylistFolderAssignSheet: View {
    @Environment(\.dismiss) private var dismiss

    let folderId: String
    let folderName: String
    let allPlaylists: [UserPlaylistRecord]
    var folderStore: PlaylistFolderStore

    var body: some View {
        NavigationStack {
            ZStack {
                PastelMeshBackground()

                List {
                    ForEach(allPlaylists, id: \.playlistId) { playlist in
                        let owner = folderStore.folder(containingPlaylistId: playlist.playlistId)
                        let inCurrent = owner?.id == folderId

                        Button {
                            if inCurrent {
                                folderStore.removePlaylist(playlist.playlistId, fromFolder: folderId)
                            } else {
                                folderStore.movePlaylist(playlist.playlistId, toFolder: folderId)
                            }
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: inCurrent ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(inCurrent ? AppTheme.accentPrimary : AppTheme.textTertiary)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(playlist.name)
                                        .foregroundStyle(AppTheme.textPrimary)
                                    if let owner, owner.id != folderId {
                                        Text("当前位于：\(owner.name)（点击将移入）")
                                            .font(.caption2)
                                            .foregroundStyle(AppTheme.textSecondary)
                                    } else {
                                        Text("\(playlist.decodedTracks().count) 首歌曲")
                                            .font(.caption2)
                                            .foregroundStyle(AppTheme.textSecondary)
                                    }
                                }
                                Spacer()
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .navigationTitle("分配到「\(folderName)」")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}

private func folderColor(fromHex hex: String) -> Color {
    let cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        .trimmingCharacters(in: CharacterSet(charactersIn: "#"))
    guard cleaned.count == 6, let value = UInt64(cleaned, radix: 16) else {
        return AppTheme.accentPrimary
    }
    let r = Double((value >> 16) & 0xFF) / 255.0
    let g = Double((value >> 8) & 0xFF) / 255.0
    let b = Double(value & 0xFF) / 255.0
    return Color(red: r, green: g, blue: b)
}
