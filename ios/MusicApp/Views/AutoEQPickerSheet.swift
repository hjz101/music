import SwiftUI
import UniformTypeIdentifiers
import MusicCore

struct AutoEQPickerSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    @State private var searchText = ""
    @State private var customProfiles: [AutoEQProfile] = []
    @State private var showImportPaste = false
    @State private var pasteName = ""
    @State private var pasteContent = ""
    @State private var showFileImporter = false
    @State private var bindToActiveDevice = true
    @State private var statusMessage: String?

    private let store = CustomAutoEQStore()

    private var allProfiles: [AutoEQProfile] {
        customProfiles + AutoEQCatalog.builtInProfiles
    }

    private var filteredProfiles: [AutoEQProfile] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return allProfiles }
        return allProfiles.filter {
            $0.displayName.lowercased().contains(q)
                || $0.category.lowercased().contains(q)
                || $0.matchKeywords.contains(where: { $0.lowercased().contains(q) })
        }
    }

    private var matchedDeviceProfile: AutoEQProfile? {
        AutoEQCatalog.matchConnectedDevice(env.currentAudioOutputName, customProfiles: customProfiles)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                PastelMeshBackground()

                List {
                    if let matched = matchedDeviceProfile {
                        Section("已识别当前输出设备") {
                            HStack(spacing: 12) {
                                Image(systemName: "airpodspro")
                                    .font(.title3)
                                    .foregroundStyle(AppTheme.accentMint)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(matched.displayName)
                                        .font(.subheadline.weight(.semibold))
                                    Text("匹配输出「\(env.currentAudioOutputName)」· 前级 \(String(format: "%+.1f", matched.preampDB)) dB")
                                        .font(.caption2)
                                        .foregroundStyle(AppTheme.textSecondary)
                                }
                                Spacer()
                                Button("一键应用") {
                                    applyProfile(matched)
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                            }
                            .padding(.vertical, 4)
                        }
                    }

                    Section {
                        Toggle(isOn: $bindToActiveDevice) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("应用后同时绑定到当前设备")
                                    .font(.subheadline.weight(.medium))
                                Text("当前输出：\(env.currentAudioOutputName.isEmpty ? "本机扬声器" : env.currentAudioOutputName)")
                                    .font(.caption2)
                                    .foregroundStyle(AppTheme.textSecondary)
                            }
                        }
                        .tint(AppTheme.accentPrimary)

                        HStack(spacing: 10) {
                            Button {
                                showFileImporter = true
                            } label: {
                                Label("导入 AutoEQ .txt", systemImage: "doc.badge.plus")
                                    .font(.caption.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)

                            Button {
                                showImportPaste = true
                            } label: {
                                Label("粘贴参数文本", systemImage: "doc.on.clipboard")
                                    .font(.caption.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                        }
                    } header: {
                        Text("导入与绑定")
                    } footer: {
                        Text("支持 AutoEQ 开源项目的 GraphicEQ 与 ParametricEQ（EqualizerAPO）标准 .txt 频响校准文件。")
                    }

                    if let statusMessage {
                        Section {
                            Text(statusMessage)
                                .font(.caption)
                                .foregroundStyle(AppTheme.accentMint)
                        }
                    }

                    Section("耳机声学补偿库（\(filteredProfiles.count) 款）") {
                        ForEach(filteredProfiles) { profile in
                            Button {
                                applyProfile(profile)
                            } label: {
                                HStack(spacing: 10) {
                                    VStack(alignment: .leading, spacing: 3) {
                                        HStack(spacing: 6) {
                                            Text(profile.displayName)
                                                .font(.subheadline.weight(.semibold))
                                                .foregroundStyle(AppTheme.textPrimary)
                                            if profile.isCustom {
                                                GlassBadge(text: "导入", tint: AppTheme.accentPrimary)
                                            }
                                        }
                                        Text("\(profile.category) · Preamp \(String(format: "%+.1f", profile.preampDB)) dB")
                                            .font(.caption2)
                                            .foregroundStyle(AppTheme.textSecondary)
                                    }
                                    Spacer()
                                    miniCurvePreview(gains: profile.tenBandGains)
                                }
                                .padding(.vertical, 2)
                            }
                            .buttonStyle(.plain)
                            .swipeActions(edge: .trailing) {
                                if profile.isCustom {
                                    Button(role: .destructive) {
                                        store.remove(id: profile.id)
                                        customProfiles = store.loadAll()
                                    } label: {
                                        Label("删除", systemImage: "trash")
                                    }
                                }
                            }
                        }
                    }
                }
                .scrollContentBackground(.hidden)
                .searchable(text: $searchText, prompt: "搜索耳机品牌或型号（如 AirPods / XM5 / HD600）")
            }
            .navigationTitle("AutoEQ 耳机声学库")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .onAppear {
                customProfiles = store.loadAll()
            }
            .fileImporter(
                isPresented: $showFileImporter,
                allowedContentTypes: [.plainText, .text],
                allowsMultipleSelection: false
            ) { result in
                handleFileImport(result)
            }
            .sheet(isPresented: $showImportPaste) {
                NavigationStack {
                    Form {
                        Section("配置名称") {
                            TextField("例如：AirPods Pro 2 哈曼 2019", text: $pasteName)
                        }
                        Section("粘贴 AutoEQ GraphicEQ / ParametricEQ 文本") {
                            TextEditor(text: $pasteContent)
                                .frame(minHeight: 180)
                                .font(.caption.monospaced())
                        }
                    }
                    .navigationTitle("粘贴 AutoEQ 参数")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("取消") { showImportPaste = false }
                        }
                        ToolbarItem(placement: .confirmationAction) {
                            Button("导入并应用") {
                                if let parsed = AutoEQParser.parse(pasteContent, name: pasteName) {
                                    store.save(parsed)
                                    customProfiles = store.loadAll()
                                    applyProfile(parsed)
                                    pasteName = ""
                                    pasteContent = ""
                                    showImportPaste = false
                                } else {
                                    statusMessage = "未识别到有效的 GraphicEQ 或 Filter 参数行"
                                    showImportPaste = false
                                }
                            }
                            .disabled(pasteContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    }
                }
                .presentationDetents([.medium, .large])
            }
        }
    }

    private func applyProfile(_ profile: AutoEQProfile) {
        let updated = profile.apply(to: env.equalizerSettings)
        env.equalizerSettings = updated
        if bindToActiveDevice {
            env.saveCurrentEQForActiveDevice()
        }
        statusMessage = "已应用「\(profile.displayName)」10 段声学补偿" + (bindToActiveDevice ? "并绑定当前设备" : "")
    }

    private func handleFileImport(_ result: Result<[URL], Error>) {
        guard case .success(let urls) = result, let url = urls.first else { return }
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        guard let text = try? String(contentsOf: url, encoding: .utf8) else {
            statusMessage = "读取文件失败，请确认文件为 UTF-8 文本"
            return
        }
        let baseName = url.deletingPathExtension().lastPathComponent
        guard let parsed = AutoEQParser.parse(text, name: baseName) else {
            statusMessage = "未能解析「\(baseName)」，请确认为标准 AutoEQ GraphicEQ/ParametricEQ 文件"
            return
        }
        store.save(parsed)
        customProfiles = store.loadAll()
        applyProfile(parsed)
    }

    private func miniCurvePreview(gains: [Double]) -> some View {
        HStack(alignment: .center, spacing: 2) {
            ForEach(0..<min(10, gains.count), id: \.self) { idx in
                let g = gains[idx]
                let normalized = max(2, min(20, 10 + g * 1.1))
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(g >= 0 ? AppTheme.accentPrimary.opacity(0.85) : AppTheme.accentMint.opacity(0.75))
                    .frame(width: 3, height: normalized)
            }
        }
        .frame(height: 22)
    }
}
