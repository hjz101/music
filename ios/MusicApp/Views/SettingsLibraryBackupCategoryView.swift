import MusicCore
import SwiftUI

struct SettingsLibraryBackupCategoryView: View {
    @Environment(AppEnvironment.self) private var env

    private enum ActiveSheet: String, Identifiable {
        case storageCleaner
        case encryptedBackup
        case incrementalCloudSync
        case autoOrganizerPipeline
        case deduplicateLibrary
        case smartRulePlaylists
        case smartPromptPlaylist
        case playlistFolders
        case offlineBundleExport
        case scrobble
        var id: String { rawValue }
    }

    @State private var activeSheet: ActiveSheet?
    @State private var cacheUsageBytes: Int64 = 0
    @State private var cacheCapMB: Int = 1024
    @State private var reclaimableBytesPreview: Int64?
    @State private var feedbackMessage: String?
    @State private var exportedBackupURL: URL?
    @State private var selectedWebDAVSourceId: String?
    @State private var isSyncingWebDAV = false
    @State private var pendingWebDAVRestoreData: Data?
    @State private var pendingWebDAVRestorePreview: WebDAVBackupPreview?
    @State private var lastWebDAVSync: WebDAVBackupSyncRecord?

    private var cacheUsageRatio: Double {
        let capBytes = max(1.0, Double(cacheCapMB) * 1024.0 * 1024.0)
        return min(1.0, max(0.0, Double(cacheUsageBytes) / capBytes))
    }

    private var activeWebDAVSource: RemoteSourceRecord? {
        let sources = env.remoteLibraryManager.webDAVSources
        if let id = selectedWebDAVSourceId, let matched = sources.first(where: { $0.sourceId == id }) {
            return matched
        }
        return sources.first
    }

    var body: some View {
        ZStack {
            SettingsBackdropView()

            ScrollView(showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 16) {
                    storageHealthAndCacheCard

                    backupAndCloudSyncCard

                    libraryToolsAndScrobbleCard
                }
                .padding(.horizontal, 18)
                .padding(.top, 10)
                .padding(.bottom, 156)
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                SettingsFeedbackBanner(isLoading: false, message: feedbackMessage) {
                    feedbackMessage = nil
                }
            }
        }
        .navigationTitle("曲库与备份")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .onAppear {
            refreshCacheMetrics()
            lastWebDAVSync = WebDAVBackupSyncService.loadLastSyncRecord()
            if selectedWebDAVSourceId == nil {
                if let savedId = lastWebDAVSync?.sourceId,
                   env.remoteLibraryManager.webDAVSources.contains(where: { $0.sourceId == savedId }) {
                    selectedWebDAVSourceId = savedId
                } else {
                    selectedWebDAVSourceId = env.remoteLibraryManager.webDAVSources.first?.sourceId
                }
            }
        }
        .task {
            let scanner = StorageHealthScanner(
                configuration: .live(
                    streamCacheDirectory: env.streamCacheManager.directory,
                    downloadsDirectory: env.downloadManager.downloadsDirectory
                )
            )
            let report = await scanner.scan()
            reclaimableBytesPreview = report.reclaimableBytes
        }
        .sheet(item: $activeSheet) { sheet in
            Group {
                switch sheet {
                case .storageCleaner:
                    StorageHealthCleanerSheet {
                        refreshCacheMetrics()
                        Task {
                            let scanner = StorageHealthScanner(
                                configuration: .live(
                                    streamCacheDirectory: env.streamCacheManager.directory,
                                    downloadsDirectory: env.downloadManager.downloadsDirectory
                                )
                            )
                            let report = await scanner.scan()
                            reclaimableBytesPreview = report.reclaimableBytes
                        }
                    }
                case .encryptedBackup:
                    EncryptedBackupSyncSheet(smartRuleStore: env.smartRuleStore)
                case .incrementalCloudSync:
                    IncrementalCloudSyncSheet()
                case .autoOrganizerPipeline:
                    LocalLibraryAutoPipelineSheet()
                case .deduplicateLibrary:
                    LibraryDeduplicateSheet()
                case .smartRulePlaylists:
                    SmartRulePlaylistsSheet(store: env.smartRuleStore)
                case .smartPromptPlaylist:
                    SmartPromptPlaylistSheet()
                case .playlistFolders:
                    PlaylistFoldersSheet(folderStore: .shared)
                case .offlineBundleExport:
                    OfflineBundleExportSheet()
                case .scrobble:
                    ScrobbleSettingsSheet()
                }
            }
            .environment(env)
            .preferredColorScheme(env.appearanceMode.colorScheme)
        }
        .alert(
            "从 WebDAV 恢复备份",
            isPresented: Binding(
                get: { pendingWebDAVRestorePreview != nil },
                set: {
                    if !$0 {
                        pendingWebDAVRestorePreview = nil
                        pendingWebDAVRestoreData = nil
                    }
                }
            )
        ) {
            Button("取消", role: .cancel) {
                pendingWebDAVRestorePreview = nil
                pendingWebDAVRestoreData = nil
            }
            Button("确认合并恢复") {
                confirmWebDAVRestore()
            }
        } message: {
            if let preview = pendingWebDAVRestorePreview {
                Text(webDAVPreviewMessage(preview))
            }
        }
    }

    // MARK: - Storage Health & Cache Caps

    private var storageHealthAndCacheCard: some View {
        let capLabel = cacheCapMB >= 1024 ? "\(cacheCapMB / 1024) GB" : "\(cacheCapMB) MB"
        let offlineCapMB = env.playlistOfflineSyncStore.maxDownloadStorageMB
        let offlineCapLabel = offlineCapMB == 0 ? "不限空间" : "\(offlineCapMB / 1024) GB"
        let cleanerSubtitle: String = {
            if let reclaimableBytesPreview {
                return reclaimableBytesPreview > 0
                    ? "可安全回收 \(SettingsFormatters.formatByteSize(reclaimableBytesPreview))（流缓存 · 孤儿 .caf · 封面 · 临时导出）"
                    : "空间状态健康 · 随时扫描流缓存、孤儿 .caf 与临时导出"
            }
            return "扫描流缓存、离线下载、孤儿 .caf、封面缓存与临时导出"
        }()

        return VStack(spacing: 14) {
            SettingsFeatureRow(
                icon: "sparkles.rectangle.stack.fill",
                tint: AppTheme.accentSecondary,
                title: "存储空间体检与一键清理",
                subtitle: cleanerSubtitle
            ) {
                activeSheet = .storageCleaner
            }

            Divider().overlay(AppTheme.surfaceSubtle)

            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .stroke(AppTheme.surfaceSubtle, lineWidth: 3.5)
                    Circle()
                        .trim(from: 0, to: max(0.05, cacheUsageRatio))
                        .stroke(AppTheme.skyGradient, style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Text("\(Int((cacheUsageRatio * 100).rounded()))%")
                        .font(.system(size: 8.5, weight: .bold, design: .rounded))
                        .foregroundStyle(AppTheme.textSecondary)
                }
                .frame(width: 36, height: 36)

                VStack(alignment: .leading, spacing: 2) {
                    Text("流媒体播放缓存：\(SettingsFormatters.formatByteSize(cacheUsageBytes))")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Text("边听边存\(env.cacheWhilePlayingEnabled ? "开" : "关") · 当前上限 \(capLabel)")
                        .font(.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                }

                Spacer(minLength: 6)

                Menu {
                    Button {
                        env.cacheWhilePlayingEnabled.toggle()
                    } label: {
                        Label(
                            env.cacheWhilePlayingEnabled ? "关闭边听边存" : "开启边听边存",
                            systemImage: env.cacheWhilePlayingEnabled ? "internaldrive.fill" : "internaldrive"
                        )
                    }
                    Divider()
                    Section("流媒体缓存上限") {
                        ForEach([500, 1024, 2048], id: \.self) { mb in
                            Button {
                                updateCacheCap(mb)
                            } label: {
                                let label = mb >= 1024 ? "上限 \(mb / 1024) GB" : "上限 \(mb) MB"
                                if cacheCapMB == mb {
                                    Label(label, systemImage: "checkmark")
                                } else {
                                    Text(label)
                                }
                            }
                        }
                    }
                    Divider()
                    Button("清空播放缓存", role: .destructive) {
                        try? env.streamCacheManager.clearAll()
                        refreshCacheMetrics()
                        feedbackMessage = "已清空播放缓存"
                    }
                } label: {
                    Text(capLabel)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppTheme.accentPrimary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(AppTheme.surfacePill, in: Capsule())
                        .overlay(Capsule().strokeBorder(AppTheme.borderHairline, lineWidth: 0.7))
                }
            }

            Divider().overlay(AppTheme.surfaceSubtle)

            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("离线下载上限（已下载 \(env.downloadManager.downloadedRecords.count) 首）")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Text("当前占用 \(SettingsFormatters.formatByteSize(env.downloadManager.totalDownloadedBytes())) · 超限时自动清理最久未听")
                        .font(.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 6)

                Menu {
                    ForEach([0, 1024, 2048, 5120, 10240], id: \.self) { mb in
                        Button {
                            setOfflineDownloadCap(mb)
                        } label: {
                            let label = mb == 0 ? "离线下载：不限空间" : "离线下载上限：\(mb / 1024) GB"
                            if offlineCapMB == mb {
                                Label(label, systemImage: "checkmark")
                            } else {
                                Text(label)
                            }
                        }
                    }
                    Divider()
                    Button {
                        runManualOfflinePrune()
                    } label: {
                        Label("立即按上限清理最久下载", systemImage: "trash.slash")
                    }
                } label: {
                    Text(offlineCapLabel)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppTheme.accentMint)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(AppTheme.surfacePill, in: Capsule())
                        .overlay(Capsule().strokeBorder(AppTheme.borderHairline, lineWidth: 0.7))
                }
            }
        }
        .padding(14)
        .glassCard(cornerRadius: 22)
    }

    // MARK: - Encrypted & Traditional Backup / WebDAV Sync

    private var backupAndCloudSyncCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            SettingsFeatureRow(
                icon: "arrow.triangle.2.circlepath.icloud.fill",
                tint: AppTheme.accentMint,
                title: "CRDT 跨设备增量云同步与秒级续播",
                subtitle: IncrementalCloudSyncStore.shared.autoSyncEnabled
                    ? "自动增量同步已开启 · 支持 WebDAV / 自建 Worker"
                    : "歌单/红心/进度无冲突合并 · 换机从上一秒接着听"
            ) {
                activeSheet = .incrementalCloudSync
            }

            Divider().overlay(AppTheme.surfaceSubtle)

            SettingsFeatureRow(
                icon: "wand.and.stars",
                tint: AppTheme.accentLavender,
                title: "本地曲库全自动声学整理流水线",
                subtitle: "一键刮削 · 补词 · 专辑 LUFS · 假无损鉴定 · 查重与归档"
            ) {
                activeSheet = .autoOrganizerPipeline
            }

            Divider().overlay(AppTheme.surfaceSubtle)

            SettingsFeatureRow(
                icon: "lock.icloud",
                tint: AppTheme.accentPrimary,
                title: "全量加密备份与云同步",
                subtitle: "AES-256-GCM 端到端加密，支持文件、iCloud 与 WebDAV 同步"
            ) {
                activeSheet = .encryptedBackup
            }

            Divider().overlay(AppTheme.surfaceSubtle)

            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("传统本地 JSON 备份与恢复")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Text("仅包含收藏、歌单、订阅链接及远端配置，绝不导出密码或 API Key")
                        .font(.caption2)
                        .foregroundStyle(AppTheme.textSecondary)
                }

                HStack(spacing: 10) {
                    Button {
                        prepareBackupExport()
                    } label: {
                        Label("生成备份", systemImage: "square.and.arrow.up")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(AppTheme.textPrimary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(AppTheme.surfacePill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(AppTheme.borderHairline, lineWidth: 0.7)
                            )
                    }
                    .buttonStyle(.plain)

                    Button {
                        DocumentPickerPresenter.shared.present(mode: .backupJSON) { urls in
                            if let url = urls.first {
                                handleBackupImport(url: url)
                            }
                        }
                    } label: {
                        Label("导入 JSON", systemImage: "square.and.arrow.down")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(AppTheme.accentPrimary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(AppTheme.surfacePill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(AppTheme.borderHairline, lineWidth: 0.7)
                            )
                    }
                    .buttonStyle(.plain)
                }

                if let exportedBackupURL {
                    ShareLink(item: exportedBackupURL) {
                        Label("分享 / 保存备份文件（\(exportedBackupURL.lastPathComponent)）", systemImage: "doc.badge.arrow.up")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(AppTheme.accentInkForeground)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(AppTheme.accentInk, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }

            Divider().overlay(AppTheme.surfaceSubtle)

            webDAVCloudSyncRow
        }
        .padding(14)
        .glassCard(cornerRadius: 22)
    }

    @ViewBuilder
    private var webDAVCloudSyncRow: some View {
        let sources = env.remoteLibraryManager.webDAVSources
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "icloud.and.arrow.up")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.skyGradient)
                VStack(alignment: .leading, spacing: 2) {
                    Text("WebDAV 云端配置同步")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                    if let last = lastWebDAVSync {
                        Text("上次\(last.direction)：\(last.syncedAt.formatted(date: .abbreviated, time: .shortened)) · \(last.sourceName)")
                            .font(.caption2)
                            .foregroundStyle(AppTheme.textSecondary)
                            .lineLimit(1)
                    } else {
                        Text("将零密钥 JSON 备份直存到你的 NAS / WebDAV 网盘")
                            .font(.caption2)
                            .foregroundStyle(AppTheme.textSecondary)
                    }
                }
                Spacer()
                if sources.count > 1, let active = activeWebDAVSource {
                    Menu {
                        ForEach(sources, id: \.sourceId) { src in
                            Button {
                                selectedWebDAVSourceId = src.sourceId
                            } label: {
                                if src.sourceId == active.sourceId {
                                    Label(src.name, systemImage: "checkmark")
                                } else {
                                    Text(src.name)
                                }
                            }
                        }
                    } label: {
                        Text(active.name)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(AppTheme.accentPrimary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(AppTheme.surfacePill, in: Capsule())
                            .overlay(Capsule().strokeBorder(AppTheme.borderHairline, lineWidth: 0.7))
                    }
                } else if let active = activeWebDAVSource {
                    GlassBadge(text: active.name, tint: AppTheme.accentPrimary)
                }
            }

            if let active = activeWebDAVSource {
                HStack(spacing: 10) {
                    Button {
                        Task { await runWebDAVBackupUpload(source: active) }
                    } label: {
                        HStack(spacing: 6) {
                            if isSyncingWebDAV {
                                ProgressView().controlSize(.small)
                            } else {
                                Image(systemName: "arrow.up.to.line")
                            }
                            Text("上传云端")
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(AppTheme.surfacePill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(AppTheme.borderHairline, lineWidth: 0.7)
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(isSyncingWebDAV)

                    Button {
                        Task { await runWebDAVBackupFetch(source: active) }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.down.to.line")
                            Text("从云端恢复")
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppTheme.accentPrimary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(AppTheme.surfacePill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(AppTheme.borderHairline, lineWidth: 0.7)
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(isSyncingWebDAV)
                }
            } else {
                Text("在「音源与网盘」添加任意 WebDAV 源后即可启用云端同步。")
                    .font(.caption)
                    .foregroundStyle(AppTheme.textTertiary)
            }
        }
    }

    // MARK: - Library Management, Playlists & Scrobble

    private var libraryToolsAndScrobbleCard: some View {
        let scrobbler = env.scrobbleService
        let activeLabels = [
            scrobbler.listenBrainzEnabled ? "ListenBrainz" : nil,
            scrobbler.lastFmEnabled ? "Last.fm" : nil
        ].compactMap { $0 }

        return VStack(spacing: 14) {
            SettingsFeatureRow(
                icon: "doc.on.doc.fill",
                tint: AppTheme.accentRose,
                title: "曲库查重与冗余整理",
                subtitle: "识别重复收藏、低码率副本与跨源同曲目，一键保留高音质版本"
            ) {
                activeSheet = .deduplicateLibrary
            }

            Divider().overlay(AppTheme.surfaceSubtle)

            SettingsFeatureRow(
                icon: "line.3.horizontal.decrease.circle.fill",
                tint: AppTheme.accentLavender,
                title: "规则智能歌单（Smart Rules）",
                subtitle: "按艺人、评分、标签、音质与最近播放自动动态聚合歌单"
            ) {
                activeSheet = .smartRulePlaylists
            }

            Divider().overlay(AppTheme.surfaceSubtle)

            SettingsFeatureRow(
                icon: "wand.and.stars",
                tint: AppTheme.accentPrimary,
                title: "AI 场景智能歌单",
                subtitle: "自然语言描述心情/场景一键生成歌单（开箱可用 + 可选大模型）"
            ) {
                activeSheet = .smartPromptPlaylist
            }

            Divider().overlay(AppTheme.surfaceSubtle)

            SettingsFeatureRow(
                icon: "folder.badge.gearshape",
                tint: AppTheme.accentSecondary,
                title: "歌单文件夹与分组管理",
                subtitle: "创建文件夹整理歌单层级，支持批量归类与折叠"
            ) {
                activeSheet = .playlistFolders
            }

            Divider().overlay(AppTheme.surfaceSubtle)

            SettingsFeatureRow(
                icon: "car.fill",
                tint: AppTheme.accentMint,
                title: "离线曲库 / 车载 U 盘 ZIP 导出",
                subtitle: "打包无损音频、内嵌封面、LRC 歌词与 M3U8 车载歌单"
            ) {
                activeSheet = .offlineBundleExport
            }

            Divider().overlay(AppTheme.surfaceSubtle)

            SettingsFeatureRow(
                icon: "waveform.path.ecg.rectangle",
                tint: AppTheme.accentMint,
                title: "听歌打卡（Scrobble）",
                subtitle: activeLabels.isEmpty
                    ? "同步听歌记录到 ListenBrainz / Last.fm"
                    : "已启用：\(activeLabels.joined(separator: " + "))\(scrobbler.pendingEntries.isEmpty ? "" : " · 待传 \(scrobbler.pendingEntries.count)")"
            ) {
                activeSheet = .scrobble
            }
        }
        .padding(14)
        .glassCard(cornerRadius: 22)
    }

    // MARK: - Actions

    private func refreshCacheMetrics() {
        cacheUsageBytes = env.streamCacheManager.currentUsageBytes()
        cacheCapMB = max(500, Int(env.streamCacheManager.maxBytes / (1024 * 1024)))
    }

    private func updateCacheCap(_ newMB: Int) {
        cacheCapMB = newMB
        let bytes = Int64(newMB) * 1024 * 1024
        UserDefaults.standard.set(Int(bytes), forKey: AppEnvironment.streamCacheCapKey)
        env.streamCacheManager.maxBytes = bytes
        cacheUsageBytes = env.streamCacheManager.currentUsageBytes()
    }

    private func setOfflineDownloadCap(_ mb: Int) {
        env.playlistOfflineSyncStore.maxDownloadStorageMB = mb
        guard mb > 0 else { return }
        let res = env.enforceOfflineDownloadStorageCap()
        if res.removedCount > 0 {
            feedbackMessage = "已清理 \(res.removedCount) 首最久未听下载，释放 \(SettingsFormatters.formatByteSize(res.freedBytes))"
        }
    }

    private func runManualOfflinePrune() {
        let res = env.enforceOfflineDownloadStorageCap()
        let used = SettingsFormatters.formatByteSize(env.downloadManager.totalDownloadedBytes())
        feedbackMessage = res.removedCount > 0
            ? "已释放 \(SettingsFormatters.formatByteSize(res.freedBytes))（清理 \(res.removedCount) 首），当前占用 \(used)"
            : "当前离线下载共占用 \(used)，无需清理"
    }

    private func prepareBackupExport() {
        do {
            let data = try LibraryBackupService.exportJSON(
                libraryStore: env.libraryStore,
                pluginManager: env.pluginManager,
                remoteLibraryManager: env.remoteLibraryManager,
                curationStore: env.curationStore
            )
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyyMMdd-HHmmss"
            let filename = "music-backup-\(formatter.string(from: Date())).json"
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(filename)
            try data.write(to: url, options: .atomic)
            exportedBackupURL = url
            feedbackMessage = "备份已生成（不含密码与密钥），请点击下方按钮保存或分享。"
        } catch {
            feedbackMessage = "导出备份失败：\(LogRedactor.redact(error.localizedDescription))"
        }
    }

    private func handleBackupImport(url: URL) {
        let accessed = url.startAccessingSecurityScopedResource()
        defer {
            if accessed { url.stopAccessingSecurityScopedResource() }
            DocumentPickerPresenter.cleanupTemporaryCopyIfNeeded(url)
        }
        do {
            let data = try Data(contentsOf: url)
            let summary = try LibraryBackupService.importJSON(
                data,
                libraryStore: env.libraryStore,
                pluginManager: env.pluginManager,
                remoteLibraryManager: env.remoteLibraryManager,
                curationStore: env.curationStore
            )
            var parts: [String] = []
            parts.append("收藏 +\(summary.favoritesAdded)")
            parts.append("歌单 +\(summary.playlistsAdded)")
            parts.append("订阅 +\(summary.subscriptionsAdded)")
            parts.append("远端源 +\(summary.remoteSourcesAdded)")
            if let cm = summary.curationMerge, (cm.taggedTracksAdded + cm.ratingsAdded + cm.skippedEntriesAdded) > 0 {
                if cm.taggedTracksAdded > 0 { parts.append("标签 +\(cm.taggedTracksAdded)") }
                if cm.ratingsAdded > 0 { parts.append("评分 +\(cm.ratingsAdded)") }
                if cm.skippedEntriesAdded > 0 { parts.append("黑名单 +\(cm.skippedEntriesAdded)") }
            }
            var msg = "备份导入完成：" + parts.joined(separator: "、")
            if summary.remoteSourcesAdded > 0 {
                msg += "。请在「音源与网盘」远端源卡片长按补充 Keychain 密码。"
            }
            if summary.subscriptionsAdded > 0 {
                msg += " 可在「音源与网盘」点击「更新订阅」同步订阅插件。"
            }
            if !summary.pluginSourceURLs.isEmpty {
                msg += " 备份另含 \(summary.pluginSourceURLs.count) 个独立插件链接，可通过「从 URL 导入」恢复。"
            }
            feedbackMessage = msg
        } catch {
            feedbackMessage = "导入备份失败：\(LogRedactor.redact(error.localizedDescription))"
        }
    }

    private func runWebDAVBackupUpload(source: RemoteSourceRecord) async {
        guard let provider = env.remoteLibraryManager.webDAVProvider(forSourceId: source.sourceId) else {
            feedbackMessage = "所选 WebDAV 源不可用，请检查远端配置。"
            return
        }
        isSyncingWebDAV = true
        defer { isSyncingWebDAV = false }
        do {
            let result = try await WebDAVBackupSyncService.uploadBackup(
                to: provider,
                libraryStore: env.libraryStore,
                pluginManager: env.pluginManager,
                remoteLibraryManager: env.remoteLibraryManager,
                curationStore: env.curationStore
            )
            let record = WebDAVBackupSyncRecord(
                sourceId: result.sourceId,
                sourceName: result.sourceName,
                remotePath: result.remotePath,
                syncedAt: result.uploadedAt,
                direction: "上传"
            )
            WebDAVBackupSyncService.saveLastSyncRecord(record)
            lastWebDAVSync = record
            feedbackMessage = "已上传零密钥备份到「\(result.sourceName)」（\(result.remotePath)，\(SettingsFormatters.formatByteSize(Int64(result.byteCount)))）。"
        } catch {
            feedbackMessage = "上传云端备份失败：\(LogRedactor.redact(error.localizedDescription))"
        }
    }

    private func runWebDAVBackupFetch(source: RemoteSourceRecord) async {
        guard let provider = env.remoteLibraryManager.webDAVProvider(forSourceId: source.sourceId) else {
            feedbackMessage = "所选 WebDAV 源不可用，请检查远端配置。"
            return
        }
        isSyncingWebDAV = true
        defer { isSyncingWebDAV = false }
        do {
            let fetched = try await WebDAVBackupSyncService.fetchRemoteBackup(from: provider)
            pendingWebDAVRestoreData = fetched.data
            pendingWebDAVRestorePreview = fetched.preview
        } catch {
            feedbackMessage = "拉取云端备份失败：\(LogRedactor.redact(error.localizedDescription))"
        }
    }

    private func confirmWebDAVRestore() {
        guard let data = pendingWebDAVRestoreData, let preview = pendingWebDAVRestorePreview else { return }
        pendingWebDAVRestoreData = nil
        pendingWebDAVRestorePreview = nil
        do {
            let summary = try WebDAVBackupSyncService.applyRemoteBackup(
                data: data,
                libraryStore: env.libraryStore,
                pluginManager: env.pluginManager,
                remoteLibraryManager: env.remoteLibraryManager,
                curationStore: env.curationStore
            )
            let record = WebDAVBackupSyncRecord(
                sourceId: preview.sourceId,
                sourceName: preview.sourceName,
                remotePath: preview.remotePath,
                syncedAt: Date(),
                direction: "恢复"
            )
            WebDAVBackupSyncService.saveLastSyncRecord(record)
            lastWebDAVSync = record

            var msg = "已从「\(preview.sourceName)」合并恢复：收藏 +\(summary.favoritesAdded)、歌单 +\(summary.playlistsAdded)、订阅 +\(summary.subscriptionsAdded)、远端源 +\(summary.remoteSourcesAdded)。"
            if summary.remoteSourcesAdded > 0 {
                msg += " 新增远端源请在「音源与网盘」中长按补充 Keychain 密码。"
            }
            feedbackMessage = msg
        } catch {
            feedbackMessage = "恢复云端备份失败：\(LogRedactor.redact(error.localizedDescription))"
        }
    }

    private func webDAVPreviewMessage(_ preview: WebDAVBackupPreview) -> String {
        let timeStr = preview.exportedAt.formatted(date: .abbreviated, time: .shortened)
        return "来源：\(preview.sourceName)\n备份时间：\(timeStr)\n内容：收藏 \(preview.favoritesCount) 首、歌单 \(preview.playlistsCount) 个、订阅 \(preview.subscriptionsCount) 条、远端源 \(preview.remoteSourcesCount) 个。\n合并恢复不会覆盖已有收藏，密码需另行补充。"
    }
}
