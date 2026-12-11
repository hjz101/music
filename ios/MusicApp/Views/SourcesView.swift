import MusicCore
import SwiftUI
import UniformTypeIdentifiers

struct SourcesView: View {
    @Environment(AppEnvironment.self) private var env

    @State private var showURLImport = false
    @State private var importURLString = ""
    @State private var showFileImporter = false
    @State private var isImporting = false
    @State private var importFeedback: String?
    @State private var selectedPluginForConfig: InstalledPluginRecord?
    @State private var showAddRemoteSource = false
    @State private var cacheUsageBytes: Int64 = 0
    @State private var cacheCapMB: Int = 1024

    private var catalogPlugins: [InstalledPluginRecord] {
        env.pluginManager.installedPlugins.filter { $0.protocolKind == .musicFree }
    }

    private var resolverPlugins: [InstalledPluginRecord] {
        env.pluginManager.installedPlugins.filter { $0.protocolKind != .musicFree }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                PastelMeshBackground(
                    artworkURL: env.playerService.currentTrack?.artworkURL,
                    artworkOpacity: 0.14
                )

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 22) {
                        if let importFeedback {
                            HStack(spacing: 10) {
                                Image(systemName: "info.circle.fill")
                                    .foregroundStyle(AppTheme.accentPrimary)
                                Text(importFeedback)
                                    .font(.footnote)
                                    .foregroundStyle(AppTheme.textPrimary)
                                Spacer()
                                Button {
                                    self.importFeedback = nil
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.caption.bold())
                                        .foregroundStyle(AppTheme.textSecondary)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(14)
                            .glassCard(cornerRadius: 18)
                        }

                        playbackAndCacheSection

                        VStack(alignment: .leading, spacing: 10) {
                            GlassSectionHeader(
                                title: "目录 / 搜索插件",
                                subtitle: "MusicFree 协议，提供搜歌、歌单与歌词",
                                actionTitle: "导入",
                                action: { showFileImporter = true }
                            )
                            if catalogPlugins.isEmpty {
                                emptyGlassHint("暂未导入目录插件，点击右上角 + 通过 URL 订阅或本地 .js 文件导入")
                            } else {
                                VStack(spacing: 10) {
                                    ForEach(catalogPlugins, id: \.pluginId) { plugin in
                                        pluginCard(plugin, resolverIndex: nil, resolverTotal: 0)
                                    }
                                }
                            }
                        }

                        VStack(alignment: .leading, spacing: 10) {
                            GlassSectionHeader(
                                title: "直链解析源",
                                subtitle: "LX Music / QT 协议，按顺序优先尝试高音质解析"
                            )
                            if resolverPlugins.isEmpty {
                                emptyGlassHint("暂未导入直链解析源，导入 .js 脚本后即可自动接管无损与 Hi-Res 解析")
                            } else {
                                VStack(spacing: 10) {
                                    ForEach(Array(resolverPlugins.enumerated()), id: \.element.pluginId) { idx, plugin in
                                        pluginCard(plugin, resolverIndex: idx, resolverTotal: resolverPlugins.count)
                                    }
                                }
                            }
                        }

                        VStack(alignment: .leading, spacing: 10) {
                            GlassSectionHeader(
                                title: "远端曲库",
                                subtitle: "WebDAV（NAS/网盘）与 OpenSubsonic（Navidrome/Jellyfin）",
                                actionTitle: "添加",
                                action: { showAddRemoteSource = true }
                            )
                            if env.remoteLibraryManager.sources.isEmpty {
                                Button {
                                    showAddRemoteSource = true
                                } label: {
                                    HStack(spacing: 12) {
                                        Image(systemName: "plus.circle.fill")
                                            .font(.title3)
                                            .foregroundStyle(AppTheme.mintGradient)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text("添加 WebDAV / OpenSubsonic 曲库")
                                                .font(.subheadline.weight(.semibold))
                                                .foregroundStyle(AppTheme.textPrimary)
                                            Text("密码仅加密存储于系统 Keychain")
                                                .font(.caption)
                                                .foregroundStyle(AppTheme.textSecondary)
                                        }
                                        Spacer()
                                        Image(systemName: "chevron.right")
                                            .font(.caption.bold())
                                            .foregroundStyle(AppTheme.textTertiary)
                                    }
                                    .padding(14)
                                    .glassCard(cornerRadius: 20)
                                }
                                .buttonStyle(.plain)
                            } else {
                                VStack(spacing: 10) {
                                    ForEach(env.remoteLibraryManager.sources, id: \.sourceId) { source in
                                        remoteSourceCard(source)
                                    }
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 8)
                    .padding(.bottom, env.playerService.currentTrack == nil ? 96 : 156)
                }
            }
            .navigationTitle("源管理")
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button {
                            importURLString = ""
                            showURLImport = true
                        } label: {
                            Label("从 URL / 订阅导入", systemImage: "link")
                        }
                        Button {
                            DispatchQueue.main.async { showFileImporter = true }
                        } label: {
                            Label("导入本地 .js 文件", systemImage: "doc")
                        }
                        Button {
                            showAddRemoteSource = true
                        } label: {
                            Label("添加 WebDAV / OpenSubsonic", systemImage: "server.rack")
                        }
                    } label: {
                        if isImporting {
                            ProgressView().tint(AppTheme.accentInk)
                        } else {
                            Image(systemName: "plus")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(AppTheme.textPrimary)
                        }
                    }
                }
            }
            .alert("输入插件或订阅 URL", isPresented: $showURLImport) {
                TextField("https://.../plugin.js 或 plugins.json", text: $importURLString)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button("取消", role: .cancel) {}
                Button("导入") {
                    Task { await runURLImport() }
                }
            }
            .sheet(isPresented: $showFileImporter) {
                DocumentPickerSheet(
                    mode: .pluginScripts,
                    onPicked: { urls in
                        showFileImporter = false
                        Task { await handleFileImport(.success(urls)) }
                    },
                    onCancelled: {
                        showFileImporter = false
                    }
                )
                .ignoresSafeArea()
            }
            .sheet(item: $selectedPluginForConfig) { plugin in
                PluginConfigSheet(plugin: plugin)
                    .environment(env)
                    .preferredColorScheme(env.appearanceMode.colorScheme)
            }
            .sheet(isPresented: $showAddRemoteSource) {
                AddRemoteSourceSheet()
                    .environment(env)
                    .preferredColorScheme(env.appearanceMode.colorScheme)
            }
            .onAppear {
                cacheUsageBytes = env.streamCacheManager.currentUsageBytes()
                cacheCapMB = max(500, Int(env.streamCacheManager.maxBytes / (1024 * 1024)))
            }
        }
    }

    private var playbackAndCacheSection: some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                Menu {
                    ForEach(AudioQuality.allCases, id: \.self) { quality in
                        Button {
                            env.playerService.preferredQuality = quality
                        } label: {
                            if quality == env.playerService.preferredQuality {
                                Label(quality.displayName, systemImage: "checkmark")
                            } else {
                                Text(quality.displayName)
                            }
                        }
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Image(systemName: "hifispeaker.fill")
                                .foregroundStyle(AppTheme.lavenderGradient)
                            Spacer()
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.caption2)
                                .foregroundStyle(AppTheme.textTertiary)
                        }
                        Text("默认音质")
                            .font(.caption)
                            .foregroundStyle(AppTheme.textSecondary)
                        Text(env.playerService.preferredQuality.displayName)
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(AppTheme.textPrimary)
                            .lineLimit(1)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .glassCard(cornerRadius: 20)
                }

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Image(systemName: "internaldrive.fill")
                            .foregroundStyle(AppTheme.skyGradient)
                        Spacer()
                        Menu {
                            Button("上限 500 MB") { updateCacheCap(500) }
                            Button("上限 1 GB") { updateCacheCap(1024) }
                            Button("上限 2 GB") { updateCacheCap(2048) }
                            Divider()
                            Button("清空播放缓存", role: .destructive) {
                                try? env.streamCacheManager.clearAll()
                                cacheUsageBytes = env.streamCacheManager.currentUsageBytes()
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                                .font(.subheadline)
                                .foregroundStyle(AppTheme.textSecondary)
                        }
                    }
                    Text("离线 \(env.downloadManager.downloadedRecords.count) 首 · 缓存")
                        .font(.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                    Text(formatByteSize(cacheUsageBytes))
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(AppTheme.textPrimary)
                        .lineLimit(1)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .glassCard(cornerRadius: 20)
            }

            Toggle(
                isOn: Binding(
                    get: { env.playerService.preferExternalResolvers },
                    set: { newValue in
                        env.playerService.preferExternalResolvers = newValue
                        env.downloadManager.preferExternalResolvers = newValue
                    }
                )
            ) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("优先使用独立解析源（LX / QT）")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Text("开启后优先走直链解析脚本，失败自动回退原目录源")
                        .font(.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                }
            }
            .tint(AppTheme.accentPrimary)
            .padding(14)
            .glassCard(cornerRadius: 20)

            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("界面主题")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Text("雾白玻璃 / 暗夜极光 / 跟随系统")
                        .font(.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                }
                Spacer()
                Picker(
                    "主题",
                    selection: Binding(
                        get: { env.appearanceMode },
                        set: { env.appearanceMode = $0 }
                    )
                ) {
                    ForEach(AppAppearanceMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 196)
            }
            .padding(14)
            .glassCard(cornerRadius: 20)
        }
    }

    private func pluginCard(
        _ plugin: InstalledPluginRecord,
        resolverIndex: Int?,
        resolverTotal: Int
    ) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 7) {
                    Text(plugin.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                        .lineLimit(1)
                    GlassBadge(
                        text: plugin.protocolKind.displayBadge,
                        tint: plugin.protocolKind == .musicFree ? AppTheme.accentSecondary : AppTheme.accentPrimary
                    )
                }
                HStack(spacing: 6) {
                    Text("v\(plugin.version)")
                    let platforms = plugin.decodedSupportedPlatforms()
                    if !platforms.isEmpty {
                        Text("· " + platforms.map { $0.uppercased() }.joined(separator: "/"))
                    }
                }
                .font(.caption)
                .foregroundStyle(AppTheme.textSecondary)
                .lineLimit(1)
            }

            Spacer(minLength: 4)

            if let idx = resolverIndex, resolverTotal > 1 {
                HStack(spacing: 4) {
                    Button {
                        env.pluginManager.moveResolver(fromOffsets: IndexSet(integer: idx), toOffset: max(0, idx - 1))
                    } label: {
                        Image(systemName: "chevron.up")
                            .font(.caption2.bold())
                            .foregroundStyle(idx > 0 ? AppTheme.textPrimary : AppTheme.textTertiary)
                            .frame(width: 26, height: 26)
                            .background(AppTheme.surfaceSubtle, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .disabled(idx == 0)

                    Button {
                        env.pluginManager.moveResolver(fromOffsets: IndexSet(integer: idx), toOffset: min(resolverTotal, idx + 2))
                    } label: {
                        Image(systemName: "chevron.down")
                            .font(.caption2.bold())
                            .foregroundStyle(idx < resolverTotal - 1 ? AppTheme.textPrimary : AppTheme.textTertiary)
                            .frame(width: 26, height: 26)
                            .background(AppTheme.surfaceSubtle, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .disabled(idx >= resolverTotal - 1)
                }
            }

            Button {
                selectedPluginForConfig = plugin
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.textSecondary)
                    .frame(width: 34, height: 34)
                    .background(AppTheme.surfaceSubtle, in: Circle())
            }
            .buttonStyle(.plain)

            Toggle("", isOn: Binding(
                get: { plugin.isEnabled },
                set: { newVal in
                    Task {
                        do {
                            try await env.pluginManager.setEnabled(newVal, forPluginId: plugin.pluginId)
                        } catch {
                            importFeedback = LogRedactor.redact(error.localizedDescription)
                        }
                    }
                }
            ))
            .labelsHidden()
            .tint(AppTheme.accentPrimary)
        }
        .padding(14)
        .glassCard(cornerRadius: 20)
        .contextMenu {
            Button {
                selectedPluginForConfig = plugin
            } label: {
                Label("插件配置 / 变量", systemImage: "slider.horizontal.3")
            }
            Button(role: .destructive) {
                try? env.pluginManager.deletePlugin(id: plugin.pluginId)
            } label: {
                Label("删除插件", systemImage: "trash")
            }
        }
    }

    private func remoteSourceCard(_ source: RemoteSourceRecord) -> some View {
        HStack(spacing: 12) {
            Image(systemName: source.kind == .webdav ? "externaldrive.connected.to.line.below" : "server.rack")
                .font(.title3.weight(.semibold))
                .foregroundStyle(source.kind == .webdav ? AppTheme.mintGradient : AppTheme.roseGradient)
                .frame(width: 34, height: 34)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(source.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                        .lineLimit(1)
                    GlassBadge(
                        text: source.kind.displayName,
                        tint: source.kind == .webdav ? AppTheme.accentMint : AppTheme.accentRose
                    )
                }
                Text(source.baseURLString)
                    .font(.caption)
                    .foregroundStyle(AppTheme.textSecondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            Button(role: .destructive) {
                try? env.remoteLibraryManager.deleteSource(id: source.sourceId)
            } label: {
                Image(systemName: "trash")
                    .font(.caption.bold())
                    .foregroundStyle(AppTheme.accentRose)
                    .frame(width: 34, height: 34)
                    .background(AppTheme.accentRose.opacity(0.10), in: Circle())
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .glassCard(cornerRadius: 20)
    }

    private func emptyGlassHint(_ text: String) -> some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(AppTheme.textSecondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .glassCard(cornerRadius: 18, fillOpacity: 0.72)
    }

    private func updateCacheCap(_ newMB: Int) {
        cacheCapMB = newMB
        let bytes = Int64(newMB) * 1024 * 1024
        UserDefaults.standard.set(Int(bytes), forKey: AppEnvironment.streamCacheCapKey)
        env.streamCacheManager.maxBytes = bytes
        cacheUsageBytes = env.streamCacheManager.currentUsageBytes()
    }

    private func formatByteSize(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    private func runURLImport() async {
        let trimmed = importURLString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed) else {
            importFeedback = "URL 格式无效"
            return
        }
        isImporting = true
        defer { isImporting = false }
        do {
            let records = try await env.pluginManager.importFromURL(url)
            importFeedback = "成功导入 \(records.count) 个插件：\(records.map(\.name).joined(separator: "、"))"
        } catch {
            importFeedback = LogRedactor.redact(error.localizedDescription)
        }
    }

    private func handleFileImport(_ result: Result<[URL], Error>) async {
        isImporting = true
        defer { isImporting = false }
        switch result {
        case .failure(let err):
            importFeedback = LogRedactor.redact(err.localizedDescription)
        case .success(let urls):
            var importedNames: [String] = []
            var errors: [String] = []
            for url in urls {
                let accessed = url.startAccessingSecurityScopedResource()
                defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                do {
                    let code = try String(contentsOf: url, encoding: .utf8)
                    let rec = try await env.pluginManager.importPlugin(code: code, sourceURL: nil)
                    importedNames.append(rec.name)
                } catch {
                    errors.append("\(url.lastPathComponent): \(LogRedactor.redact(error.localizedDescription))")
                }
            }
            if !importedNames.isEmpty && errors.isEmpty {
                importFeedback = "已导入：\(importedNames.joined(separator: "、"))"
            } else if !errors.isEmpty {
                importFeedback = (importedNames.isEmpty ? "" : "成功：\(importedNames.joined(separator: "、"))\n") + errors.joined(separator: "\n")
            }
        }
    }
}
