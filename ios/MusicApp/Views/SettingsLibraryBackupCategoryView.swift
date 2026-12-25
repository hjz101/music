import MusicCore
import SwiftUI
import UIKit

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

    private let twoColumns = [
        GridItem(.flexible(), spacing: 14),
        GridItem(.flexible(), spacing: 14)
    ]

    @State private var activeSheet: ActiveSheet?
    @State private var showSmartPlaylistPicker = false
    @State private var isAdvancedDrawerExpanded = false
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

    private var reclaimablePillText: String {
        guard let bytes = reclaimableBytesPreview else { return "扫描体检" }
        return bytes > 0 ? "可收 \(SettingsFormatters.formatByteSize(bytes))" : "空间健康"
    }

    private var scrobblePillText: String {
        let scrobbler = env.scrobbleService
        let enabledCount = (scrobbler.listenBrainzEnabled ? 1 : 0) + (scrobbler.lastFmEnabled ? 1 : 0)
        if enabledCount == 0 { return "未开启" }
        if !scrobbler.pendingEntries.isEmpty {
            return "待传 \(scrobbler.pendingEntries.count)"
        }
        if enabledCount == 2 { return "双平台" }
        return scrobbler.listenBrainzEnabled ? "ListenBrainz" : "Last.fm"
    }

    var body: some View {
        ZStack {
            SettingsBackdropView()

            ScrollView(showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 15) {
                    storageHealthHeroCard
                    cloudSyncAndBackupGrid
                    autoOrganizerHeroCard
                    libraryToolsFourGrid
                    scrobbleCompactCard
                    advancedCacheAndLegacyDrawer
                }
                .padding(.horizontal, 18)
                .padding(.top, 12)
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
        .confirmationDialog("选择智能歌单引擎", isPresented: $showSmartPlaylistPicker, titleVisibility: .visible) {
            Button("规则智能歌单（Smart Rules）") {
                activeSheet = .smartRulePlaylists
            }
            Button("AI 场景智能歌单") {
                activeSheet = .smartPromptPlaylist
            }
            Button("取消", role: .cancel) {}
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

    // MARK: - Top Storage Health Hero Card

    private var storageHealthHeroCard: some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            activeSheet = .storageCleaner
        } label: {
            HStack(spacing: 14) {
                LibraryPlanDEmblem(icon: "sparkles.rectangle.stack.fill", tint: AppTheme.accentRose, size: 46)

                VStack(alignment: .leading, spacing: 7) {
                    Text("存储空间体检与清理")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(AppTheme.textPrimary)
                        .lineLimit(1)

                    LibraryPlanDPill(text: reclaimablePillText, tint: AppTheme.accentRose)
                }

                Spacer(minLength: 8)

                ZStack {
                    Circle()
                        .stroke(AppTheme.accentRose.opacity(0.18), lineWidth: 5)
                    Circle()
                        .trim(from: 0, to: max(0.06, cacheUsageRatio))
                        .stroke(AppTheme.roseGradient, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Text("\(Int((cacheUsageRatio * 100).rounded()))%")
                        .font(.system(size: 10.5, weight: .bold, design: .rounded))
                        .foregroundStyle(AppTheme.textPrimary)
                }
                .frame(width: 48, height: 48)
            }
            .padding(16)
            .frame(maxWidth: .infinity, minHeight: 102, alignment: .leading)
            .libraryPlanDSurface(tint: AppTheme.accentRose)
            .contentShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    // MARK: - 2-Column Cloud Sync & Encrypted Backup

    private var cloudSyncAndBackupGrid: some View {
        let autoSyncOn = IncrementalCloudSyncStore.shared.autoSyncEnabled
        return LazyVGrid(columns: twoColumns, spacing: 14) {
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                activeSheet = .incrementalCloudSync
            } label: {
                LibraryPlanDTileLabel(
                    icon: "arrow.triangle.2.circlepath.icloud.fill",
                    title: "CRDT 增量云同步",
                    pill: autoSyncOn ? "自动开启" : "手动同步",
                    tint: AppTheme.accentMint,
                    minHeight: 122
                )
            }
            .buttonStyle(.plain)

            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                activeSheet = .encryptedBackup
            } label: {
                LibraryPlanDTileLabel(
                    icon: "lock.icloud.fill",
                    title: "全量加密备份",
                    pill: "AES-256",
                    tint: AppTheme.accentSecondary,
                    minHeight: 122
                )
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - Full-Width Acoustic Auto-Organizer Hero Card

    private var autoOrganizerHeroCard: some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            activeSheet = .autoOrganizerPipeline
        } label: {
            HStack(spacing: 14) {
                LibraryPlanDEmblem(icon: "wand.and.stars", tint: AppTheme.accentLavender, size: 46)

                VStack(alignment: .leading, spacing: 8) {
                    Text("本地曲库全自动声学整理")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(AppTheme.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.9)

                    HStack(spacing: 5) {
                        ForEach(["刮削", "LUFS", "假无损", "归档"], id: \.self) { tag in
                            Text(tag)
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(AppTheme.accentLavender)
                                .lineLimit(1)
                                .padding(.horizontal, 7.5)
                                .padding(.vertical, 3.5)
                                .background(AppTheme.accentLavender.opacity(0.14), in: Capsule())
                        }
                    }
                }

                Spacer(minLength: 4)

                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(AppTheme.textTertiary)
            }
            .padding(16)
            .frame(maxWidth: .infinity, minHeight: 98, alignment: .leading)
            .libraryPlanDSurface(tint: AppTheme.accentLavender)
            .contentShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    // MARK: - 2×2 Library Tools Grid

    private var libraryToolsFourGrid: some View {
        LazyVGrid(columns: twoColumns, spacing: 14) {
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                activeSheet = .deduplicateLibrary
            } label: {
                LibraryPlanDTileLabel(
                    icon: "doc.on.doc.fill",
                    title: "曲库智能查重",
                    pill: "保留无损",
                    tint: AppTheme.accentRose,
                    minHeight: 112
                )
            }
            .buttonStyle(.plain)

            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                activeSheet = .playlistFolders
            } label: {
                LibraryPlanDTileLabel(
                    icon: "folder.badge.gearshape",
                    title: "歌单文件夹",
                    pill: "层级分组",
                    tint: AppTheme.accentSecondary,
                    minHeight: 112
                )
            }
            .buttonStyle(.plain)

            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                showSmartPlaylistPicker = true
            } label: {
                LibraryPlanDTileLabel(
                    icon: "line.3.horizontal.decrease.circle.fill",
                    title: "智能歌单",
                    pill: "规则·AI",
                    tint: AppTheme.accentPrimary,
                    minHeight: 112
                )
            }
            .buttonStyle(.plain)

            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                activeSheet = .offlineBundleExport
            } label: {
                LibraryPlanDTileLabel(
                    icon: "car.fill",
                    title: "车载 ZIP 导出",
                    pill: "无损·M3U8",
                    tint: AppTheme.accentMint,
                    minHeight: 112
                )
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - Compact Scrobble Card

    private var scrobbleCompactCard: some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            activeSheet = .scrobble
        } label: {
            HStack(spacing: 14) {
                LibraryPlanDEmblem(icon: "waveform.path.ecg.rectangle", tint: AppTheme.accentMint, size: 42)

                VStack(alignment: .leading, spacing: 5) {
                    Text("听歌打卡（Scrobble）")
                        .font(.system(size: 15.5, weight: .bold))
                        .foregroundStyle(AppTheme.textPrimary)
                        .lineLimit(1)

                    LibraryPlanDPill(text: scrobblePillText, tint: AppTheme.accentMint)
                }

                Spacer(minLength: 8)

                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(AppTheme.textTertiary)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .libraryPlanDSurface(tint: AppTheme.accentMint)
            .contentShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Collapsible Drawer: Cache Caps, Offline Prune, Legacy JSON & WebDAV Sync

    private var advancedCacheAndLegacyDrawer: some View {
        let capLabel = cacheCapMB >= 1024 ? "\(cacheCapMB / 1024) GB" : "\(cacheCapMB) MB"
        let offlineCapMB = env.playlistOfflineSyncStore.maxDownloadStorageMB
        let offlineCapLabel = offlineCapMB == 0 ? "不限空间" : "\(offlineCapMB / 1024) GB"

        return VStack(alignment: .leading, spacing: 0) {
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                    isAdvancedDrawerExpanded.toggle()
                }
            } label: {
                HStack(spacing: 12) {
                    LibraryPlanDEmblem(icon: "externaldrive.badge.timemachine", tint: AppTheme.accentPrimary, size: 36)

                    VStack(alignment: .leading, spacing: 4) {
                        Text("高级缓存上限与传统 JSON / WebDAV 备份")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(AppTheme.textPrimary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)

                        LibraryPlanDPill(
                            text: isAdvancedDrawerExpanded ? "收起选项" : "上限 \(capLabel)",
                            tint: AppTheme.accentPrimary
                        )
                    }

                    Spacer(minLength: 6)

                    Image(systemName: "chevron.down")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(AppTheme.textTertiary)
                        .rotationEffect(.degrees(isAdvancedDrawerExpanded ? 180 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isAdvancedDrawerExpanded {
                VStack(alignment: .leading, spacing: 14) {
                    Divider().overlay(AppTheme.surfaceSubtle).padding(.top, 14)

                    // Stream cache controls
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("流媒体缓存：\(SettingsFormatters.formatByteSize(cacheUsageBytes))")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(AppTheme.textPrimary)
                            Text("边听边存\(env.cacheWhilePlayingEnabled ? "开" : "关") · 上限 \(capLabel)")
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

                    // Offline download storage cap & manual prune
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("离线下载（已下 \(env.downloadManager.downloadedRecords.count) 首）")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(AppTheme.textPrimary)
                            Text("已用 \(SettingsFormatters.formatByteSize(env.downloadManager.totalDownloadedBytes())) · 超限自动清理")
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

                    Divider().overlay(AppTheme.surfaceSubtle)

                    // Legacy JSON backup & import
                    VStack(alignment: .leading, spacing: 10) {
                        Text("传统本地 JSON 备份（零密钥）")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.textPrimary)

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

                    // Legacy WebDAV Sync
                    webDAVCloudSyncRow
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(16)
        .libraryPlanDSurface(tint: AppTheme.accentPrimary)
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

// MARK: - Plan D Self-Contained Card Primitives

fileprivate struct LibraryPlanDEmblem: View {
    let icon: String
    let tint: Color
    var size: CGFloat = 40

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.32, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [tint, tint.opacity(0.72)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .shadow(color: tint.opacity(0.24), radius: 6, y: 3)
            Image(systemName: icon)
                .font(.system(size: size * 0.44, weight: .bold))
                .foregroundStyle(.white)
        }
        .frame(width: size, height: size)
    }
}

fileprivate struct LibraryPlanDPill: View {
    let text: String
    let tint: Color

    var body: some View {
        Text(text)
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(tint)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(tint.opacity(0.14), in: Capsule())
            .overlay(Capsule().strokeBorder(tint.opacity(0.22), lineWidth: 0.6))
    }
}

fileprivate struct LibraryPlanDTileLabel: View {
    let icon: String
    let title: String
    let pill: String
    let tint: Color
    var minHeight: CGFloat = 112

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                LibraryPlanDEmblem(icon: icon, tint: tint, size: 40)
                Spacer(minLength: 4)
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(AppTheme.textTertiary)
            }

            Spacer(minLength: 4)

            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(AppTheme.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)

                LibraryPlanDPill(text: pill, tint: tint)
            }
        }
        .padding(15)
        .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .leading)
        .libraryPlanDSurface(tint: tint)
        .contentShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
    }
}

fileprivate extension View {
    func libraryPlanDSurface(tint: Color, cornerRadius: CGFloat = 26) -> some View {
        self
            .background(
                LinearGradient(
                    colors: [tint.opacity(0.14), tint.opacity(0.04)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            )
            .glassCard(cornerRadius: cornerRadius, tint: tint)
    }
}
