import MusicCore
import SwiftUI

struct EncryptedBackupSyncSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    var smartRuleStore: SmartRulePlaylistStore? = nil

    @State private var useEncryption = true
    @State private var password = ""
    @State private var confirmPassword = ""
    @State private var showPassword = false
    @State private var selectedWebDAVSourceId: String = ""
    @State private var isBusy = false
    @State private var statusMessage: String?
    @State private var errorMessage: String?
    @State private var exportedFileURL: URL?
    @State private var pendingWebDAVData: Data?
    @State private var pendingWebDAVPreview: WebDAVBackupPreview?
    @State private var localAndCloudFiles: [BackupFileItem] = []
    @State private var lastSyncRecord: WebDAVBackupSyncRecord?
    @State private var fallbackSmartRuleStore = SmartRulePlaylistStore()

    private var activeSmartRuleStore: SmartRulePlaylistStore {
        smartRuleStore ?? fallbackSmartRuleStore
    }

    private var webDAVSources: [RemoteSourceRecord] {
        env.remoteLibraryManager.sources.filter { $0.kind == .webdav }
    }

    private var isICloudReady: Bool {
        CloudDriveBackupHelper.isICloudAvailable()
    }

    var body: some View {
        NavigationStack {
            ZStack {
                PastelMeshBackground()

                List {
                    scopeSummarySection
                    encryptionConfigSection
                    filesAndICloudSection
                    webDAVSyncSection

                    if !localAndCloudFiles.isEmpty {
                        savedBackupFilesSection
                    }

                    if let statusMessage {
                        Section {
                            Text(statusMessage)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(AppTheme.accentMint)
                                .listRowBackground(AppTheme.surfaceRow)
                        }
                    }

                    if let errorMessage {
                        Section {
                            Text(errorMessage)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(AppTheme.accentRose)
                                .listRowBackground(AppTheme.surfaceRow)
                        }
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .navigationTitle("全量加密备份与同步")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .onAppear {
                if selectedWebDAVSourceId.isEmpty, let first = webDAVSources.first {
                    selectedWebDAVSourceId = first.sourceId
                }
                lastSyncRecord = WebDAVBackupSyncService.loadLastSyncRecord()
                refreshSavedFiles()
            }
        }
    }

    // MARK: - Sections

    private var scopeSummarySection: some View {
        let offsetsCount = LibraryBackupService.readLyricOffsets().count
        return Section {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("备份覆盖范围", systemImage: "externaldrive.badge.checkmark")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Spacer()
                    GlassBadge(
                        text: useEncryption ? "AES-256-GCM" : "明文 JSON",
                        tint: useEncryption ? AppTheme.accentPrimary : AppTheme.accentSecondary
                    )
                }

                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    scopePill("红心收藏", value: "\(env.libraryStore.favorites.count) 首")
                    scopePill("本地歌单", value: "\(env.libraryStore.playlists.count) 个")
                    scopePill("播放历史", value: "\(env.libraryStore.playHistory.count) 条")
                    scopePill("插件订阅", value: "\(env.pluginManager.subscriptions.count) 个")
                    scopePill("歌词偏移", value: "\(offsetsCount) 首")
                    scopePill("标签与规则", value: "\(activeSmartRuleStore.rules.count) 条")
                }

                Text("包含自定义主题配置（\(env.customThemeStore.config.name)）与曲目策展标签，不含明文密码与 Keychain 密钥。")
                    .font(.caption2)
                    .foregroundStyle(AppTheme.textTertiary)
            }
            .padding(.vertical, 4)
            .listRowBackground(AppTheme.surfaceRow)
        }
    }

    private func scopePill(_ label: String, value: String) -> some View {
        HStack {
            Text(label)
                .font(.caption)
                .foregroundStyle(AppTheme.textSecondary)
            Spacer()
            Text(value)
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(AppTheme.textPrimary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(AppTheme.surfacePill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var encryptionConfigSection: some View {
        Section {
            Toggle(isOn: $useEncryption) {
                Label("启用密码加密（.xinranbackup）", systemImage: "lock.shield.fill")
                    .font(.subheadline.weight(.medium))
            }
            .tint(AppTheme.accentPrimary)
            .listRowBackground(AppTheme.surfaceRow)

            if useEncryption {
                HStack {
                    if showPassword {
                        TextField("输入备份密码（导出/恢复均需使用）", text: $password)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    } else {
                        SecureField("输入备份密码（导出/恢复均需使用）", text: $password)
                    }
                    Button {
                        showPassword.toggle()
                    } label: {
                        Image(systemName: showPassword ? "eye.slash" : "eye")
                            .foregroundStyle(AppTheme.textSecondary)
                    }
                    .buttonStyle(.plain)
                }
                .listRowBackground(AppTheme.surfaceRow)

                if !password.isEmpty {
                    SecureField("再次确认密码（导出/上传时校验）", text: $confirmPassword)
                        .listRowBackground(AppTheme.surfaceRow)
                }
            }
        } header: {
            Text("加密安全设置")
        } footer: {
            Text("使用 CryptoKit AES-256-GCM 认证加密与 SHA256 + HKDF 密钥派生，遗忘密码将无法恢复密文。")
        }
    }

    private var filesAndICloudSection: some View {
        Section {
            Button {
                exportBackupForShare()
            } label: {
                Label(
                    useEncryption ? "导出加密备份（.xinranbackup）" : "导出明文备份（.json）",
                    systemImage: "square.and.arrow.up.on.square"
                )
                .font(.subheadline.weight(.semibold))
            }
            .disabled(isBusy)
            .listRowBackground(AppTheme.surfaceRow)

            if let exportedFileURL {
                ShareLink(item: exportedFileURL) {
                    Label("分享 / 存储到「文件」或隔空投送", systemImage: "square.and.arrow.up")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.accentPrimary)
                }
                .listRowBackground(AppTheme.surfaceRowActive)
            }

            Button {
                saveBackupToCloudOrDocuments()
            } label: {
                Label(
                    isICloudReady ? "保存副本到 iCloud 云盘" : "保存副本到本机「文件」目录",
                    systemImage: isICloudReady ? "icloud.and.arrow.up" : "folder.badge.plus"
                )
                .font(.subheadline.weight(.medium))
            }
            .disabled(isBusy)
            .listRowBackground(AppTheme.surfaceRow)

            Button {
                pickBackupFileToImport()
            } label: {
                Label("从「文件 / iCloud 云盘」导入并恢复", systemImage: "tray.and.arrow.down")
                    .font(.subheadline.weight(.medium))
            }
            .disabled(isBusy)
            .listRowBackground(AppTheme.surfaceRow)
        } header: {
            Text("iCloud 云盘与「文件」导出导入")
        }
    }

    private var webDAVSyncSection: some View {
        Section {
            if webDAVSources.isEmpty {
                Text("尚未配置 WebDAV 远端源，请在「曲源 → 添加远端曲库」中先添加 WebDAV。")
                    .font(.caption)
                    .foregroundStyle(AppTheme.textSecondary)
                    .listRowBackground(AppTheme.surfaceRow)
            } else {
                Picker("WebDAV 服务器", selection: $selectedWebDAVSourceId) {
                    ForEach(webDAVSources, id: \.sourceId) { source in
                        Text(source.name).tag(source.sourceId)
                    }
                }
                .listRowBackground(AppTheme.surfaceRow)

                Button {
                    Task { await uploadToWebDAV() }
                } label: {
                    HStack {
                        Label(
                            useEncryption ? "上传加密快照到 WebDAV" : "上传 JSON 快照到 WebDAV",
                            systemImage: "icloud.and.arrow.up.fill"
                        )
                        Spacer()
                        if isBusy { ProgressView().controlSize(.small) }
                    }
                }
                .disabled(isBusy)
                .listRowBackground(AppTheme.surfaceRow)

                Button {
                    Task { await fetchFromWebDAV() }
                } label: {
                    Label("拉取并预览 WebDAV 云端备份", systemImage: "icloud.and.arrow.down.fill")
                }
                .disabled(isBusy)
                .listRowBackground(AppTheme.surfaceRow)

                if let preview = pendingWebDAVPreview {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("云端备份预览（\(preview.sourceName)）")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(AppTheme.textPrimary)
                            Spacer()
                            GlassBadge(
                                text: preview.isEncrypted ? "已解密" : "明文",
                                tint: AppTheme.accentMint
                            )
                        }
                        Text("收藏 \(preview.favoritesCount) · 歌单 \(preview.playlistsCount) · 历史 \(preview.playHistoryCount) · 规则 \(preview.smartRulesCount) · 偏移 \(preview.lyricOffsetsCount)")
                            .font(.caption2)
                            .foregroundStyle(AppTheme.textSecondary)
                        Text("路径：\(preview.remotePath)（\(ByteCountFormatter.string(fromByteCount: Int64(preview.byteCount), countStyle: .file))）")
                            .font(.caption2)
                            .foregroundStyle(AppTheme.textTertiary)

                        Button {
                            applyPendingWebDAVBackup()
                        } label: {
                            Label("确认合并恢复到本机", systemImage: "checkmark.circle.fill")
                                .font(.caption.weight(.semibold))
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(AppTheme.accentPrimary)
                    }
                    .padding(.vertical, 4)
                    .listRowBackground(AppTheme.surfaceRowActive)
                }

                if let lastSyncRecord {
                    Text("上次同步：\(lastSyncRecord.sourceName)（\(lastSyncRecord.direction) · \(lastSyncRecord.syncedAt.formatted(date: .abbreviated, time: .shortened))）")
                        .font(.caption2)
                        .foregroundStyle(AppTheme.textTertiary)
                        .listRowBackground(AppTheme.surfaceRow)
                }
            }
        } header: {
            Text("WebDAV 跨设备云同步")
        }
    }

    private var savedBackupFilesSection: some View {
        Section {
            ForEach(localAndCloudFiles.prefix(8)) { file in
                HStack(spacing: 10) {
                    Image(systemName: file.isEncrypted ? "lock.doc.fill" : "doc.text.fill")
                        .foregroundStyle(file.isEncrypted ? AppTheme.accentPrimary : AppTheme.accentSecondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(file.fileName)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(AppTheme.textPrimary)
                            .lineLimit(1)
                        Text("\(ByteCountFormatter.string(fromByteCount: file.byteCount, countStyle: .file)) · \(file.modifiedAt.formatted(date: .abbreviated, time: .shortened))")
                            .font(.caption2)
                            .foregroundStyle(AppTheme.textTertiary)
                    }
                    Spacer()
                    Button("恢复") {
                        importFromURL(file.url)
                    }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
                .listRowBackground(AppTheme.surfaceRow)
            }
        } header: {
            Text(isICloudReady ? "iCloud / 本机历史备份" : "本机历史备份")
        }
    }

    // MARK: - Actions

    private func validateExportPasswordIfNeeded() -> String? {
        guard useEncryption else { return "" }
        let trimmed = password.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            errorMessage = "启用加密时请先输入备份密码。"
            return nil
        }
        if !confirmPassword.isEmpty && confirmPassword.trimmingCharacters(in: .whitespacesAndNewlines) != trimmed {
            errorMessage = "两次输入的密码不一致。"
            return nil
        }
        return trimmed
    }

    private func buildBackupData(password: String) throws -> Data {
        if useEncryption {
            return try LibraryBackupService.exportEncryptedBackup(
                password: password,
                libraryStore: env.libraryStore,
                pluginManager: env.pluginManager,
                remoteLibraryManager: env.remoteLibraryManager,
                curationStore: env.curationStore,
                customThemeStore: env.customThemeStore,
                smartRuleStore: activeSmartRuleStore,
                lyricOffsetsDefaults: .standard
            )
        }
        return try LibraryBackupService.exportJSON(
            libraryStore: env.libraryStore,
            pluginManager: env.pluginManager,
            remoteLibraryManager: env.remoteLibraryManager,
            curationStore: env.curationStore,
            customThemeStore: env.customThemeStore,
            smartRuleStore: activeSmartRuleStore,
            lyricOffsetsDefaults: .standard
        )
    }

    private func exportBackupForShare() {
        errorMessage = nil
        statusMessage = nil
        guard let pw = validateExportPasswordIfNeeded() else { return }
        do {
            let data = try buildBackupData(password: pw)
            let url = try CloudDriveBackupHelper.writeTemporaryExportFile(data: data, encrypted: useEncryption)
            exportedFileURL = url
            statusMessage = "已生成 \(url.lastPathComponent)（\(ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file))），可点击上方分享或存到「文件」。"
        } catch {
            errorMessage = LogRedactor.redact(error.localizedDescription)
        }
    }

    private func saveBackupToCloudOrDocuments() {
        errorMessage = nil
        statusMessage = nil
        guard let pw = validateExportPasswordIfNeeded() else { return }
        do {
            let data = try buildBackupData(password: pw)
            let savedURL: URL
            if isICloudReady {
                savedURL = try CloudDriveBackupHelper.saveToICloudDrive(data: data, encrypted: useEncryption)
                statusMessage = "已保存至 iCloud 云盘：\(savedURL.lastPathComponent)"
            } else {
                savedURL = try CloudDriveBackupHelper.saveToLocalDocuments(data: data, encrypted: useEncryption)
                statusMessage = "已保存至本机文档目录：\(savedURL.lastPathComponent)"
            }
            refreshSavedFiles()
        } catch {
            errorMessage = LogRedactor.redact(error.localizedDescription)
        }
    }

    private func pickBackupFileToImport() {
        errorMessage = nil
        statusMessage = nil
        DocumentPickerPresenter.shared.present(mode: .backupJSON) { urls in
            guard let first = urls.first else { return }
            defer { DocumentPickerPresenter.cleanupTemporaryCopyIfNeeded(first) }
            importFromURL(first)
        }
    }

    private func importFromURL(_ url: URL) {
        errorMessage = nil
        statusMessage = nil
        do {
            let data = try CloudDriveBackupHelper.readBackupFile(at: url)
            let summary = try LibraryBackupService.importBackupData(
                data,
                password: password.trimmingCharacters(in: .whitespacesAndNewlines),
                libraryStore: env.libraryStore,
                pluginManager: env.pluginManager,
                remoteLibraryManager: env.remoteLibraryManager,
                curationStore: env.curationStore,
                customThemeStore: env.customThemeStore,
                smartRuleStore: activeSmartRuleStore,
                lyricOffsetsDefaults: .standard
            )
            statusMessage = formatSummary(summary)
        } catch {
            errorMessage = LogRedactor.redact(error.localizedDescription)
        }
    }

    private func uploadToWebDAV() async {
        errorMessage = nil
        statusMessage = nil
        guard let pw = validateExportPasswordIfNeeded() else { return }
        guard let provider = env.remoteLibraryManager.webDAVProvider(forSourceId: selectedWebDAVSourceId) else {
            errorMessage = "未找到所选 WebDAV 远端源。"
            return
        }
        isBusy = true
        defer { isBusy = false }
        do {
            let result: WebDAVBackupUploadResult
            if useEncryption {
                result = try await WebDAVBackupSyncService.uploadEncryptedBackup(
                    to: provider,
                    password: pw,
                    libraryStore: env.libraryStore,
                    pluginManager: env.pluginManager,
                    remoteLibraryManager: env.remoteLibraryManager,
                    curationStore: env.curationStore,
                    customThemeStore: env.customThemeStore,
                    smartRuleStore: activeSmartRuleStore,
                    lyricOffsetsDefaults: .standard
                )
            } else {
                result = try await WebDAVBackupSyncService.uploadBackup(
                    to: provider,
                    libraryStore: env.libraryStore,
                    pluginManager: env.pluginManager,
                    remoteLibraryManager: env.remoteLibraryManager,
                    curationStore: env.curationStore,
                    customThemeStore: env.customThemeStore,
                    smartRuleStore: activeSmartRuleStore,
                    lyricOffsetsDefaults: .standard
                )
            }
            let record = WebDAVBackupSyncRecord(
                sourceId: result.sourceId,
                sourceName: result.sourceName,
                remotePath: result.remotePath,
                syncedAt: result.uploadedAt,
                direction: result.isEncrypted ? "加密上传" : "上传"
            )
            WebDAVBackupSyncService.saveLastSyncRecord(record)
            lastSyncRecord = record
            statusMessage = "已上传至 \(result.remotePath)（\(ByteCountFormatter.string(fromByteCount: Int64(result.byteCount), countStyle: .file))）"
        } catch {
            errorMessage = LogRedactor.redact(error.localizedDescription)
        }
    }

    private func fetchFromWebDAV() async {
        errorMessage = nil
        statusMessage = nil
        guard let provider = env.remoteLibraryManager.webDAVProvider(forSourceId: selectedWebDAVSourceId) else {
            errorMessage = "未找到所选 WebDAV 远端源。"
            return
        }
        let pw = password.trimmingCharacters(in: .whitespacesAndNewlines)
        if useEncryption && pw.isEmpty {
            errorMessage = "拉取加密备份前请先输入解密密码。"
            return
        }
        isBusy = true
        defer { isBusy = false }
        do {
            let fetched: (data: Data, preview: WebDAVBackupPreview)
            if useEncryption {
                fetched = try await WebDAVBackupSyncService.fetchEncryptedRemoteBackup(from: provider, password: pw)
            } else {
                fetched = try await WebDAVBackupSyncService.fetchRemoteBackup(from: provider)
            }
            pendingWebDAVData = fetched.data
            pendingWebDAVPreview = fetched.preview
            statusMessage = "已拉取并验证云端备份，请确认下方预览后合并恢复。"
        } catch {
            errorMessage = LogRedactor.redact(error.localizedDescription)
        }
    }

    private func applyPendingWebDAVBackup() {
        guard let data = pendingWebDAVData, let preview = pendingWebDAVPreview else { return }
        errorMessage = nil
        do {
            let summary: BackupImportSummary
            if preview.isEncrypted {
                summary = try WebDAVBackupSyncService.applyEncryptedRemoteBackup(
                    data: data,
                    password: password.trimmingCharacters(in: .whitespacesAndNewlines),
                    libraryStore: env.libraryStore,
                    pluginManager: env.pluginManager,
                    remoteLibraryManager: env.remoteLibraryManager,
                    curationStore: env.curationStore,
                    customThemeStore: env.customThemeStore,
                    smartRuleStore: activeSmartRuleStore,
                    lyricOffsetsDefaults: .standard
                )
            } else {
                summary = try WebDAVBackupSyncService.applyRemoteBackup(
                    data: data,
                    libraryStore: env.libraryStore,
                    pluginManager: env.pluginManager,
                    remoteLibraryManager: env.remoteLibraryManager,
                    curationStore: env.curationStore,
                    customThemeStore: env.customThemeStore,
                    smartRuleStore: activeSmartRuleStore,
                    lyricOffsetsDefaults: .standard
                )
            }
            let record = WebDAVBackupSyncRecord(
                sourceId: preview.sourceId,
                sourceName: preview.sourceName,
                remotePath: preview.remotePath,
                syncedAt: Date(),
                direction: preview.isEncrypted ? "加密恢复" : "恢复"
            )
            WebDAVBackupSyncService.saveLastSyncRecord(record)
            lastSyncRecord = record
            pendingWebDAVData = nil
            pendingWebDAVPreview = nil
            statusMessage = formatSummary(summary)
        } catch {
            errorMessage = LogRedactor.redact(error.localizedDescription)
        }
    }

    private func refreshSavedFiles() {
        var combined: [BackupFileItem] = []
        if let icloudDir = CloudDriveBackupHelper.iCloudDocumentsDirectory() {
            combined.append(contentsOf: CloudDriveBackupHelper.listBackupFiles(in: icloudDir))
        }
        let localDir = CloudDriveBackupHelper.localDocumentsBackupDirectory()
        combined.append(contentsOf: CloudDriveBackupHelper.listBackupFiles(in: localDir))
        var seen: Set<String> = []
        localAndCloudFiles = combined
            .filter { seen.insert($0.id).inserted }
            .sorted { $0.modifiedAt > $1.modifiedAt }
    }

    private func formatSummary(_ summary: BackupImportSummary) -> String {
        var parts: [String] = [
            "收藏 +\(summary.favoritesAdded)",
            "歌单 +\(summary.playlistsAdded)",
            "历史 +\(summary.playHistoryAdded)",
            "订阅 +\(summary.subscriptionsAdded)"
        ]
        if summary.lyricOffsetsRestored > 0 {
            parts.append("歌词偏移 +\(summary.lyricOffsetsRestored)")
        }
        if summary.customThemeRestored {
            parts.append("主题已恢复")
        }
        if let rules = summary.smartRulesMerge, (rules.rulesAdded + rules.taggedTracksAdded) > 0 {
            parts.append("标签 +\(rules.taggedTracksAdded) / 规则 +\(rules.rulesAdded)")
        }
        return "备份恢复完成：" + parts.joined(separator: "、")
    }
}
