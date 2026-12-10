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
            List {
                Section("播放与解析偏好") {
                    Picker("默认音质", selection: Bindable(env.playerService).preferredQuality) {
                        ForEach(AudioQuality.allCases, id: \.self) { quality in
                            Text(quality.displayName).tag(quality)
                        }
                    }
                    Toggle(
                        "优先使用独立解析源（LX / QT）",
                        isOn: Binding(
                            get: { env.playerService.preferExternalResolvers },
                            set: { newValue in
                                env.playerService.preferExternalResolvers = newValue
                                env.downloadManager.preferExternalResolvers = newValue
                            }
                        )
                    )
                }

                Section("离线与播放缓存") {
                    LabeledContent("已下载离线曲目", value: "\(env.downloadManager.downloadedRecords.count) 首")
                    LabeledContent("边播边存占用", value: formatByteSize(cacheUsageBytes))
                    Picker("缓存容量上限", selection: $cacheCapMB) {
                        Text("500 MB").tag(500)
                        Text("1 GB").tag(1024)
                        Text("2 GB").tag(2048)
                    }
                    .onChange(of: cacheCapMB) { _, newMB in
                        let bytes = Int64(newMB) * 1024 * 1024
                        UserDefaults.standard.set(Int(bytes), forKey: AppEnvironment.streamCacheCapKey)
                        env.streamCacheManager.maxBytes = bytes
                        cacheUsageBytes = env.streamCacheManager.currentUsageBytes()
                    }
                    Button("清空播放缓存", role: .destructive) {
                        try? env.streamCacheManager.clearAll()
                        cacheUsageBytes = env.streamCacheManager.currentUsageBytes()
                    }
                }

                if let importFeedback {
                    Section {
                        Text(importFeedback)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }

                Section {
                    if catalogPlugins.isEmpty {
                        Text("暂无目录插件（MusicFree 协议，提供搜歌与歌词）")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(catalogPlugins, id: \.pluginId) { plugin in
                            pluginRow(plugin)
                        }
                    }
                } header: {
                    Text("目录 / 搜索插件（MusicFree）")
                }

                Section {
                    if resolverPlugins.isEmpty {
                        Text("暂无直链解析源（支持 LX Music / QT .js 脚本）")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(resolverPlugins, id: \.pluginId) { plugin in
                            pluginRow(plugin)
                        }
                        .onMove { source, destination in
                            env.pluginManager.moveResolver(fromOffsets: source, toOffset: destination)
                        }
                    }
                } header: {
                    Text("直链解析源（LX / QT，按顺序优先尝试）")
                }

                Section {
                    if env.remoteLibraryManager.sources.isEmpty {
                        Text("暂无远端曲库，可添加 WebDAV（NAS/网盘）或 OpenSubsonic（Navidrome/Jellyfin）")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(env.remoteLibraryManager.sources, id: \.sourceId) { source in
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 6) {
                                        Text(source.name)
                                            .font(.body)
                                        Text(source.kind.displayName)
                                            .font(.caption2.bold())
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(Color.accentColor.opacity(0.15))
                                            .clipShape(Capsule())
                                    }
                                    Text(source.baseURLString)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                            }
                            .swipeActions {
                                Button("删除", role: .destructive) {
                                    try? env.remoteLibraryManager.deleteSource(id: source.sourceId)
                                }
                            }
                        }
                    }
                    Button {
                        showAddRemoteSource = true
                    } label: {
                        Label("添加 WebDAV / OpenSubsonic 曲库", systemImage: "plus.circle")
                    }
                } header: {
                    Text("远端曲库（WebDAV / OpenSubsonic）")
                }
            }
            .contentMargins(.bottom, env.playerService.currentTrack == nil ? 0 : 72, for: .scrollContent)
            .navigationTitle("源管理")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    EditButton()
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button {
                            importURLString = ""
                            showURLImport = true
                        } label: {
                            Label("从 URL / 订阅导入", systemImage: "link")
                        }
                        Button {
                            showFileImporter = true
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
                            ProgressView()
                        } else {
                            Image(systemName: "plus")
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
            .fileImporter(
                isPresented: $showFileImporter,
                allowedContentTypes: [.javaScript, .sourceCode, .plainText],
                allowsMultipleSelection: true
            ) { result in
                Task { await handleFileImport(result) }
            }
            .sheet(item: $selectedPluginForConfig) { plugin in
                PluginConfigSheet(plugin: plugin)
                    .environment(env)
            }
            .sheet(isPresented: $showAddRemoteSource) {
                AddRemoteSourceSheet()
                    .environment(env)
            }
            .onAppear {
                cacheUsageBytes = env.streamCacheManager.currentUsageBytes()
                cacheCapMB = max(500, Int(env.streamCacheManager.maxBytes / (1024 * 1024)))
            }
        }
    }

    private func formatByteSize(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    @ViewBuilder
    private func pluginRow(_ plugin: InstalledPluginRecord) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(plugin.name)
                        .font(.body)
                    Text(plugin.protocolKind.displayBadge)
                        .font(.caption2.bold())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.accentColor.opacity(0.15))
                        .clipShape(Capsule())
                }
                HStack(spacing: 6) {
                    Text("v\(plugin.version)")
                    let platforms = plugin.decodedSupportedPlatforms()
                    if !platforms.isEmpty {
                        Text("· " + platforms.map { $0.uppercased() }.joined(separator: "/"))
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }

            Spacer()

            Button {
                selectedPluginForConfig = plugin
            } label: {
                Image(systemName: "slider.horizontal.3")
            }
            .buttonStyle(.borderless)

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
        }
        .swipeActions {
            Button("删除", role: .destructive) {
                try? env.pluginManager.deletePlugin(id: plugin.pluginId)
            }
        }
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
