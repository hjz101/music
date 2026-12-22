import MusicCore
import SwiftUI

struct LyricTimelineEditorSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    let track: Track
    private let source: LyricDocument?
    let onSaved: ((LyricDocument) -> Void)?

    @State private var lines: [EditableLyricLine]
    @State private var undoStack: [[EditableLyricLine]] = []
    @State private var isBatchSelecting = false
    @State private var selectedIds: Set<UUID> = []
    @State private var editingLineId: UUID?
    @State private var statusBanner: String?
    @State private var errorMessage: String?
    @State private var exportedLRCURL: URL?
    @State private var exportedSRTURL: URL?

    init(
        track: Track,
        document: LyricDocument?,
        onSaved: ((LyricDocument) -> Void)? = nil
    ) {
        self.track = track
        self.source = document
        self.onSaved = onSaved
        let initial = document.map { LyricTimelineEditorCodec.editableLines(from: $0) } ?? []
        self._lines = State(initialValue: initial)
    }

    private var activeIndex: Int? {
        guard !lines.isEmpty else { return nil }
        let doc = LyricTimelineEditorCodec.toLyricDocument(lines)
        return doc.activeLineIndex(at: env.playerService.currentTime)
    }

    var body: some View {
        let player = env.playerService

        NavigationStack {
            ZStack {
                PastelMeshBackground(artworkURL: track.artworkURL, artworkOpacity: 0.14)

                VStack(spacing: 10) {
                    playbackTransportBar(player: player)
                        .padding(.horizontal, 16)
                        .padding(.top, 6)

                    if let statusBanner {
                        HStack(spacing: 8) {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(AppTheme.accentMint)
                            Text(statusBanner)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(AppTheme.textPrimary)
                            Spacer()
                            Button("关闭") { self.statusBanner = nil }
                                .font(.caption2.weight(.semibold))
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .glassCard(cornerRadius: 14)
                        .padding(.horizontal, 16)
                    }

                    if let errorMessage {
                        Text(errorMessage)
                            .font(.caption)
                            .foregroundStyle(.red)
                            .padding(.horizontal, 16)
                    }

                    if isBatchSelecting {
                        batchShiftToolbar
                            .padding(.horizontal, 16)
                    }

                    if lines.isEmpty {
                        ContentUnavailableView(
                            "暂无可编辑歌词行",
                            systemImage: "text.alignleft",
                            description: Text("点击下方“在当前时间插入歌词行”开始打点制作时间轴。")
                        )
                        .frame(maxHeight: .infinity)
                    } else {
                        List {
                            ForEach(Array(lines.enumerated()), id: \.element.id) { index, line in
                                lyricLineRow(line: line, isActive: index == activeIndex, player: player)
                                    .listRowBackground(
                                        index == activeIndex ? AppTheme.surfaceRowActive : AppTheme.surfaceRow
                                    )
                                    .swipeActions(edge: .trailing) {
                                        Button("删除", role: .destructive) {
                                            pushUndo()
                                            lines.removeAll { $0.id == line.id }
                                            selectedIds.remove(line.id)
                                        }
                                    }
                            }
                        }
                        .scrollContentBackground(.hidden)
                    }

                    bottomActionBar
                        .padding(.horizontal, 16)
                        .padding(.bottom, 10)
                }
            }
            .navigationTitle("歌词时间轴编辑器")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        performUndo()
                    } label: {
                        Image(systemName: "arrow.uturn.backward")
                    }
                    .disabled(undoStack.isEmpty)
                    .accessibilityLabel("撤销上一步")

                    Button(isBatchSelecting ? "完成多选" : "批量平移") {
                        isBatchSelecting.toggle()
                        if !isBatchSelecting {
                            selectedIds.removeAll()
                        }
                    }
                    .font(.subheadline.weight(.medium))
                }
            }
            .onChange(of: lines) { _, _ in
                refreshExportFiles()
            }
            .onAppear {
                refreshExportFiles()
            }
        }
    }

    // MARK: - Subviews

    private func playbackTransportBar(player: AudioPlayerService) -> some View {
        HStack(spacing: 12) {
            Button {
                player.togglePlayPause()
            } label: {
                Image(systemName: player.status == .playing ? "pause.circle.fill" : "play.circle.fill")
                    .font(.system(size: 32))
                    .foregroundStyle(AppTheme.accentPrimary)
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 2) {
                Text(track.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                    .lineLimit(1)
                Text("当前进度 \(LyricTimelineEditorCodec.formatLRCTimestamp(player.currentTime)) · 共 \(lines.count) 行")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(AppTheme.textSecondary)
            }

            Spacer()

            Button {
                pushUndo()
                let newLine = EditableLyricLine(time: player.currentTime, text: "新歌词行")
                lines = LyricTimelineEditorCodec.sortedByTimestamp(lines + [newLine])
                editingLineId = newLine.id
            } label: {
                Label("插入行", systemImage: "plus.circle.fill")
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(AppTheme.surfacePill, in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(12)
        .glassCard(cornerRadius: 16)
    }

    private var batchShiftToolbar: some View {
        VStack(spacing: 8) {
            HStack {
                Button(selectedIds.count == lines.count && !lines.isEmpty ? "取消全选" : "全选 (\(lines.count))") {
                    if selectedIds.count == lines.count {
                        selectedIds.removeAll()
                    } else {
                        selectedIds = Set(lines.map(\.id))
                    }
                }
                .font(.caption.weight(.semibold))

                Spacer()

                Text("已选 \(selectedIds.count) 行")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(AppTheme.textSecondary)
            }

            HStack(spacing: 8) {
                batchShiftButton("-0.5s", delta: -0.5)
                batchShiftButton("-0.1s", delta: -0.1)
                batchShiftButton("+0.1s", delta: 0.1)
                batchShiftButton("+0.5s", delta: 0.5)
            }
        }
        .padding(12)
        .glassCard(cornerRadius: 16, tint: AppTheme.accentPrimary)
    }

    private func batchShiftButton(_ title: String, delta: TimeInterval) -> some View {
        Button {
            guard !selectedIds.isEmpty else { return }
            pushUndo()
            lines = LyricTimelineEditorCodec.sortedByTimestamp(
                LyricTimelineEditorCodec.batchShift(lines, selectedIds: selectedIds, deltaSeconds: delta)
            )
            statusBanner = "已批量平移 \(selectedIds.count) 行（\(title)）"
        } label: {
            Text(title)
                .font(.caption.monospacedDigit().weight(.semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 7)
                .background(AppTheme.surfacePill, in: Capsule())
                .foregroundStyle(selectedIds.isEmpty ? AppTheme.textTertiary : AppTheme.accentPrimary)
        }
        .buttonStyle(.plain)
        .disabled(selectedIds.isEmpty)
    }

    private func lyricLineRow(line: EditableLyricLine, isActive: Bool, player: AudioPlayerService) -> some View {
        let isSelected = selectedIds.contains(line.id)
        let isEditingText = editingLineId == line.id

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                if isBatchSelecting {
                    Button {
                        if isSelected {
                            selectedIds.remove(line.id)
                        } else {
                            selectedIds.insert(line.id)
                        }
                    } label: {
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(isSelected ? AppTheme.accentPrimary : AppTheme.textTertiary)
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    player.seek(to: line.time)
                } label: {
                    Text(LyricTimelineEditorCodec.formatLRCTimestamp(line.time))
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            isActive ? AppTheme.accentPrimary : AppTheme.surfacePill,
                            in: Capsule()
                        )
                        .foregroundStyle(isActive ? .white : AppTheme.accentPrimary)
                }
                .buttonStyle(.plain)

                Spacer()

                HStack(spacing: 4) {
                    nudgeButton("-0.5", lineId: line.id, delta: -0.5)
                    nudgeButton("-0.1", lineId: line.id, delta: -0.1)
                    nudgeButton("+0.1", lineId: line.id, delta: 0.1)
                    nudgeButton("+0.5", lineId: line.id, delta: 0.5)
                    Button {
                        pushUndo()
                        lines = LyricTimelineEditorCodec.sortedByTimestamp(
                            LyricTimelineEditorCodec.setLineTimestamp(lines, id: line.id, time: player.currentTime)
                        )
                    } label: {
                        Image(systemName: "scope")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 4)
                            .background(AppTheme.accentMint.opacity(0.18), in: Capsule())
                            .foregroundStyle(AppTheme.accentMint)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("对齐当前播放时间")
                }
            }

            if isEditingText {
                VStack(spacing: 6) {
                    TextField("原歌词文本", text: Binding(
                        get: { line.text },
                        set: { newText in
                            lines = LyricTimelineEditorCodec.updateLineText(
                                lines,
                                id: line.id,
                                text: newText,
                                translation: line.translation
                            )
                        }
                    ))
                    .font(.subheadline)
                    .textFieldStyle(.roundedBorder)

                    TextField("双语译文（可选）", text: Binding(
                        get: { line.translation ?? "" },
                        set: { newTrans in
                            lines = LyricTimelineEditorCodec.updateLineText(
                                lines,
                                id: line.id,
                                text: line.text,
                                translation: newTrans
                            )
                        }
                    ))
                    .font(.caption)
                    .textFieldStyle(.roundedBorder)

                    HStack {
                        Spacer()
                        Button("完成编辑") {
                            editingLineId = nil
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppTheme.accentPrimary)
                    }
                }
            } else {
                Button {
                    pushUndo()
                    editingLineId = line.id
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(line.text.isEmpty ? "（空行，点击编辑）" : line.text)
                            .font(.subheadline.weight(isActive ? .semibold : .regular))
                            .foregroundStyle(line.text.isEmpty ? AppTheme.textTertiary : AppTheme.textPrimary)
                        if let trans = line.translation, !trans.isEmpty {
                            Text(trans)
                                .font(.caption)
                                .foregroundStyle(AppTheme.textSecondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 4)
    }

    private func nudgeButton(_ label: String, lineId: UUID, delta: TimeInterval) -> some View {
        Button {
            pushUndo()
            lines = LyricTimelineEditorCodec.sortedByTimestamp(
                LyricTimelineEditorCodec.adjustLineTimestamp(lines, id: lineId, deltaSeconds: delta)
            )
        } label: {
            Text(label)
                .font(.caption2.monospacedDigit().weight(.semibold))
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .background(AppTheme.surfacePill, in: Capsule())
                .foregroundStyle(AppTheme.textPrimary)
        }
        .buttonStyle(.plain)
    }

    private var bottomActionBar: some View {
        HStack(spacing: 10) {
            Button {
                saveToLyricOverrideStore()
            } label: {
                Label("保存到本曲", systemImage: "square.and.arrow.down.fill")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(AppTheme.accentPrimary)
            .disabled(lines.isEmpty)

            if let exportedLRCURL {
                ShareLink(item: exportedLRCURL) {
                    Label(".lrc", systemImage: "square.and.arrow.up")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(AppTheme.surfacePill, in: Capsule())
                }
                .buttonStyle(.plain)
            }

            if let exportedSRTURL {
                ShareLink(item: exportedSRTURL) {
                    Label(".srt", systemImage: "captions.bubble")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(AppTheme.surfacePill, in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - Persistence & Export

    private func pushUndo() {
        undoStack.append(lines)
        if undoStack.count > 30 {
            undoStack.removeFirst()
        }
    }

    private func performUndo() {
        guard let previous = undoStack.popLast() else { return }
        lines = previous
        statusBanner = "已撤销上一步修改"
    }

    private func saveToLyricOverrideStore() {
        errorMessage = nil
        let payload = LyricTimelineEditorCodec.serializePayload(
            lines,
            title: track.title,
            artist: track.artist,
            album: track.album,
            preserving: source
        )
        do {
            let savedDoc = try env.lyricOverrideStore.saveLyric(payload: payload, for: track)
            if env.playerService.currentTrack?.id == track.id,
               env.playerService.currentTrack?.sourceId == track.sourceId {
                env.playerService.reloadCurrentLyrics()
            }
            onSaved?(savedDoc)
            statusBanner = "已保存并应用最新歌词时间轴（共 \(savedDoc.lines.count) 行）"
        } catch {
            errorMessage = "保存歌词失败：\(error.localizedDescription)"
        }
    }

    private func refreshExportFiles() {
        guard !lines.isEmpty else {
            exportedLRCURL = nil
            exportedSRTURL = nil
            return
        }
        let baseName = WiFiTransferPolicy.sanitizeFileName("\(track.artist) - \(track.title)") ?? "lyrics"
        let exportDir = FileManager.default.temporaryDirectory.appendingPathComponent("LyricTimelineExports", isDirectory: true)
        try? FileManager.default.createDirectory(at: exportDir, withIntermediateDirectories: true)

        let lrcText = LyricTimelineEditorCodec.serializeLRC(
            lines,
            title: track.title,
            artist: track.artist,
            album: track.album,
            includeTranslationsInline: true,
            preserving: source
        )
        let lrcURL = exportDir.appendingPathComponent("\(baseName).lrc")
        if (try? lrcText.write(to: lrcURL, atomically: true, encoding: .utf8)) != nil {
            exportedLRCURL = lrcURL
        }

        let duration = env.playerService.duration > 1 ? env.playerService.duration : track.duration
        let srtText = LyricTimelineEditorCodec.serializeSRT(
            lines,
            trackDuration: duration,
            includeTranslations: true
        )
        let srtURL = exportDir.appendingPathComponent("\(baseName).srt")
        if (try? srtText.write(to: srtURL, atomically: true, encoding: .utf8)) != nil {
            exportedSRTURL = srtURL
        }
    }
}
