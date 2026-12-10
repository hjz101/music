import MusicCore
import SwiftUI

struct ImportPlaylistSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    @State private var selectedPluginId: String = ""
    @State private var urlOrText: String = ""
    @State private var customName: String = ""
    @State private var isImporting = false
    @State private var errorMessage: String?

    private var importProviders: [any MusicSourceProvider] {
        env.pluginManager.enabledCatalogProviders().filter { $0.capabilities.contains(.importSheet) }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                PastelMeshBackground()
                Form {
                if importProviders.isEmpty {
                    ContentUnavailableView(
                        "无支持歌单导入的插件",
                        systemImage: "link.badge.plus",
                        description: Text("请先在「源管理」启用实现 importMusicSheet 的 MusicFree 插件")
                    )
                } else {
                    Section("选择解析插件") {
                        Picker("来源插件", selection: $selectedPluginId) {
                            ForEach(importProviders, id: \.sourceId) { provider in
                                Text(provider.displayName).tag(provider.sourceId)
                            }
                        }
                    }

                    Section("歌单链接或 ID") {
                        TextField("粘贴分享链接、URL 或歌单 ID", text: $urlOrText, axis: .vertical)
                            .lineLimit(2...4)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        TextField("自定义歌单名称（可选）", text: $customName)
                    }

                    if let errorMessage {
                        Section {
                            Text(errorMessage)
                                .font(.footnote)
                                .foregroundStyle(.red)
                        }
                    }

                    Section {
                        Button {
                            Task { await performImport() }
                        } label: {
                            HStack {
                                Spacer()
                                if isImporting {
                                    ProgressView()
                                } else {
                                    Text("开始导入")
                                        .bold()
                                }
                                Spacer()
                            }
                        }
                        .disabled(isImporting || urlOrText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            }
            .navigationTitle("导入外部歌单")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .onAppear {
                if selectedPluginId.isEmpty, let first = importProviders.first {
                    selectedPluginId = first.sourceId
                }
            }
        }
    }

    private func performImport() async {
        guard let provider = importProviders.first(where: { $0.sourceId == selectedPluginId }) ?? importProviders.first else {
            return
        }
        let input = urlOrText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty else { return }

        isImporting = true
        errorMessage = nil
        defer { isImporting = false }

        do {
            guard let imported = try await provider.importPlaylist(urlOrText: input), !imported.tracks.isEmpty else {
                errorMessage = "未解析到任何歌曲，请检查链接是否为公开歌单"
                return
            }
            let finalName = customName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? imported.title
                : customName
            env.libraryStore.importPlaylist(name: finalName, tracks: imported.tracks)
            dismiss()
        } catch {
            errorMessage = LogRedactor.redact(error.localizedDescription)
        }
    }
}
