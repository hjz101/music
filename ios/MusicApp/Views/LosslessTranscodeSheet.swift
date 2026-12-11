import MusicCore
import SwiftUI

struct LosslessTranscodeSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    private struct CandidateItem: Identifiable {
        var id: String { track.id }
        let track: Track
        let sizeBytes: Int64
        let ext: String
    }

    @State private var candidates: [CandidateItem] = []
    @State private var isLoadingCandidates = true
    @State private var selectedIds: Set<String> = []
    @State private var replaceOriginalSingle = false
    @State private var isConverting = false
    @State private var progressCompleted = 0
    @State private var progressTotal = 0
    @State private var statusNotice: String?
    @State private var convertTask: Task<Void, Never>?

    var body: some View {
        let selectedItems = candidates.filter { selectedIds.contains($0.id) }
        let selectedSourceBytes = selectedItems.reduce(Int64(0)) { $0 + $1.sizeBytes }
        let estimatedSaveBytes = selectedItems.reduce(Int64(0)) {
            $0 + max(0, $1.sizeBytes - LocalAudioTranscoder.estimatedAACBytes(fromLosslessBytes: $1.sizeBytes))
        }

        NavigationStack {
            ZStack {
                PastelMeshBackground(artworkURL: env.playerService.currentTrack?.artworkURL, artworkOpacity: 0.14)

                List {
                    if let statusNotice {
                        Section {
                            Text(statusNotice)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(AppTheme.accentPrimary)
                                .listRowBackground(AppTheme.surfaceRowActive)
                        }
                    }

                    Section("转换设置（256 kbps AAC .m4a）") {
                        Toggle(isOn: $replaceOriginalSingle) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("转换后迁移引用并移除原单曲记录")
                                    .font(.subheadline)
                                Text("默认关闭，保留原无损单曲并新增 AAC 副本。")
                                    .font(.caption2)
                                    .foregroundStyle(AppTheme.textSecondary)
                            }
                        }
                        .tint(AppTheme.accentPrimary)
                        .disabled(isConverting)
                        .listRowBackground(AppTheme.surfaceRow)

                        if isConverting {
                            VStack(alignment: .leading, spacing: 6) {
                                ProgressView(value: Double(progressCompleted), total: Double(max(1, progressTotal)))
                                    .tint(AppTheme.accentPrimary)
                                Text("正在转码 \(progressCompleted) / \(progressTotal)...")
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.textSecondary)
                            }
                            .listRowBackground(AppTheme.surfaceRow)
                        }
                    }

                    Section("本地无损曲目（\(candidates.count) 首）") {
                        if isLoadingCandidates {
                            HStack(spacing: 10) {
                                ProgressView()
                                Text("正在扫描本地无损音频...")
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.textSecondary)
                            }
                            .listRowBackground(AppTheme.surfaceRow)
                        } else if candidates.isEmpty {
                            ContentUnavailableView(
                                "未发现本地无损单曲",
                                systemImage: "waveform.badge.checkmark",
                                description: Text("仅扫描已导入的 FLAC / WAV / AIFF / ALAC 本地单曲。")
                            )
                            .listRowBackground(Color.clear)
                        } else {
                            HStack {
                                Button(selectedIds.count == candidates.count ? "取消全选" : "全选") {
                                    if selectedIds.count == candidates.count {
                                        selectedIds.removeAll()
                                    } else {
                                        selectedIds = Set(candidates.map(\.id))
                                    }
                                }
                                .font(.caption.weight(.semibold))
                                .disabled(isConverting)
                                Spacer()
                                if selectedSourceBytes > 0 {
                                    Text("预计省 \(ByteCountFormatter.string(fromByteCount: estimatedSaveBytes, countStyle: .file))")
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(AppTheme.accentPrimary)
                                }
                            }
                            .listRowBackground(AppTheme.surfaceRowActive)

                            ForEach(candidates) { item in
                                Button {
                                    guard !isConverting else { return }
                                    if selectedIds.contains(item.id) {
                                        selectedIds.remove(item.id)
                                    } else {
                                        selectedIds.insert(item.id)
                                    }
                                } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: selectedIds.contains(item.id) ? "checkmark.circle.fill" : "circle")
                                            .foregroundStyle(selectedIds.contains(item.id) ? AppTheme.accentPrimary : AppTheme.textTertiary)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(item.track.title)
                                                .font(.subheadline.weight(.medium))
                                                .foregroundStyle(AppTheme.textPrimary)
                                                .lineLimit(1)
                                            Text("\(item.track.artist) · \(item.ext.uppercased()) · \(ByteCountFormatter.string(fromByteCount: item.sizeBytes, countStyle: .file))")
                                                .font(.caption)
                                                .foregroundStyle(AppTheme.textSecondary)
                                                .lineLimit(1)
                                        }
                                        Spacer()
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
            .navigationTitle("本地无损转 AAC")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("开始转换") {
                        startConversion(items: selectedItems)
                    }
                    .disabled(selectedItems.isEmpty || isConverting)
                }
            }
            .task {
                await reloadCandidatesAsync()
            }
            .onDisappear {
                convertTask?.cancel()
                convertTask = nil
            }
        }
    }

    private func reloadCandidatesAsync() async {
        isLoadingCandidates = true
        let found = await env.localLibraryManager.losslessSingleTrackCandidatesAsync()
        guard !Task.isCancelled else { return }
        candidates = found.map {
            CandidateItem(track: $0.track, sizeBytes: $0.fileSizeBytes, ext: $0.fileExtension)
        }
        isLoadingCandidates = false
    }

    private func startConversion(items: [CandidateItem]) {
        convertTask?.cancel()
        let supportDir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let outputDir = supportDir.appendingPathComponent("TranscodedAAC", isDirectory: true)
        let shouldReplace = replaceOriginalSingle

        convertTask = Task {
            isConverting = true
            progressCompleted = 0
            progressTotal = items.count
            defer { isConverting = false }

            var succeeded = 0
            var failed = 0
            var lastErrorMsg: String?
            var totalSaved: Int64 = 0

            for item in items {
                if Task.isCancelled { break }
                do {
                    // Migrate references (switching active AVPlayer to .m4a first) BEFORE deleting original single file.
                    let outcome = try await env.localLibraryManager.transcodeLosslessTrackToAAC(
                        item.track,
                        outputDirectory: outputDir,
                        removeOriginalSingle: false
                    )
                    if shouldReplace {
                        env.migrateTrack(item.track, to: outcome.newTrack)
                        if item.track.sourceId == "local.single" {
                            try? env.localLibraryManager.removeTrack(id: item.track.id)
                        }
                    }
                    succeeded += 1
                    totalSaved += outcome.transcodeResult.savedBytes
                } catch is CancellationError {
                    break
                } catch {
                    failed += 1
                    lastErrorMsg = LogRedactor.redact(error.localizedDescription)
                }
                progressCompleted += 1
            }

            selectedIds.removeAll()
            await reloadCandidatesAsync()
            let savedStr = ByteCountFormatter.string(fromByteCount: totalSaved, countStyle: .file)
            if failed == 0 {
                statusNotice = "转换完成：成功 \(succeeded) 首，共节省约 \(savedStr)"
            } else {
                let errDetail = lastErrorMsg.map { "（\($0)）" } ?? ""
                statusNotice = "转换结束：成功 \(succeeded) 首，失败 \(failed) 首\(errDetail)，节省约 \(savedStr)"
            }
        }
    }
}
