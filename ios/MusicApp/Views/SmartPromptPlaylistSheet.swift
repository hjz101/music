import SwiftUI
import MusicCore

struct SmartPromptPlaylistSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    @State private var promptText = ""
    @State private var isGenerating = false
    @State private var currentPlan: SmartPlaylistPlan?
    @State private var generatedTracks: [Track] = []
    @State private var savedPlaylistName: String?
    @State private var errorMessage: String?

    @State private var showAISettings = false
    @State private var useExternalAI = false
    @State private var apiBaseURL = UserDefaults.standard.string(forKey: SmartPromptPlaylistService.baseURLDefaultsKey) ?? "https://api.openai.com/v1"
    @State private var apiModel = UserDefaults.standard.string(forKey: SmartPromptPlaylistService.modelDefaultsKey) ?? "gpt-4o-mini"
    @State private var apiKeyInput = ""
    @State private var hasStoredAPIKey = false

    private let presets = [
        "深夜雨天写代码 轻音乐",
        "健身燃脂 高燃节奏",
        "90年代 粤语怀旧经典",
        "午后咖啡馆 治愈民谣",
        "周末开车兜风 轻快流行",
        "专注自习 钢琴纯音乐"
    ]

    var body: some View {
        NavigationStack {
            ZStack {
                PastelMeshBackground()

                List {
                    Section {
                        TextField("描述你的场景、心情、歌手或年代…", text: $promptText, axis: .vertical)
                            .lineLimit(2...4)

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(presets, id: \.self) { preset in
                                    Button(preset) {
                                        promptText = preset
                                        Task { await generate() }
                                    }
                                    .font(.caption.weight(.medium))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(AppTheme.surfaceRow, in: Capsule())
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.vertical, 2)
                        }

                        Button {
                            Task { await generate() }
                        } label: {
                            HStack {
                                Label(isGenerating ? "正在分析意图并策展曲目…" : "一键生成专属歌单", systemImage: "wand.and.stars")
                                    .font(.subheadline.weight(.semibold))
                                Spacer()
                                if isGenerating { ProgressView().controlSize(.small) }
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(promptText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isGenerating)
                    } header: {
                        Text("自然语言 / 场景点歌")
                    } footer: {
                        Text("默认使用本地场景引擎 + 你的收藏与多平台检索（零 API Key 开箱即用）；也可在下方接入 OpenAI 兼容大模型增强选曲。")
                    }

                    Section {
                        DisclosureGroup("可选：接入 OpenAI 兼容大模型（\(hasStoredAPIKey ? "已配置 Key" : "未配置")）", isExpanded: $showAISettings) {
                            Toggle("优先使用外部大模型策展", isOn: $useExternalAI)
                                .tint(AppTheme.accentPrimary)
                            TextField("API Base URL", text: $apiBaseURL)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                            TextField("模型名称（如 gpt-4o-mini / deepseek-chat）", text: $apiModel)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                            SecureField(hasStoredAPIKey ? "已存入 Keychain（留空保持不变）" : "输入 API Key", text: $apiKeyInput)
                            Button("保存大模型配置") {
                                saveAIConfig()
                            }
                            .buttonStyle(.bordered)
                        }
                    }

                    if let errorMessage {
                        Section {
                            Text(errorMessage).font(.caption).foregroundStyle(AppTheme.accentRose)
                        }
                    }

                    if let savedPlaylistName {
                        Section {
                            Text("已保存为本地歌单「\(savedPlaylistName)」")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(AppTheme.accentMint)
                        }
                    }

                    if let plan = currentPlan, !generatedTracks.isEmpty {
                        Section {
                            HStack(spacing: 10) {
                                Button {
                                    env.playerService.play(tracks: generatedTracks, startIndex: 0)
                                } label: {
                                    Label("立即播放", systemImage: "play.fill")
                                        .frame(maxWidth: .infinity)
                                }
                                .buttonStyle(.borderedProminent)

                                Button {
                                    guard env.libraryStore.importPlaylist(name: plan.suggestedName, tracks: generatedTracks) != nil else { return }
                                    savedPlaylistName = plan.suggestedName
                                } label: {
                                    Label("存为歌单", systemImage: "folder.badge.plus")
                                        .frame(maxWidth: .infinity)
                                }
                                .buttonStyle(.bordered)
                            }
                            .controlSize(.small)

                            ForEach(Array(generatedTracks.enumerated()), id: \.offset) { idx, track in
                                Button {
                                    env.playerService.play(tracks: generatedTracks, startIndex: idx)
                                } label: {
                                    TrackRowContent(track: track)
                                }
                                .buttonStyle(.plain)
                            }
                        } header: {
                            HStack {
                                Text("\(plan.suggestedName)（\(generatedTracks.count) 首）")
                                Spacer()
                                GlassBadge(text: plan.usedExternalAI ? "大模型" : "本地引擎", tint: AppTheme.accentPrimary)
                            }
                        }
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .libraryWriteFeedback(env.libraryStore)
            .navigationTitle("AI 场景智能歌单")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .onAppear {
                let stored = (try? KeychainSecretStore().get(forKey: SmartPromptPlaylistService.apiKeySecretName)) ?? ""
                hasStoredAPIKey = !stored.isEmpty
                useExternalAI = hasStoredAPIKey
            }
        }
    }

    private func saveAIConfig() {
        UserDefaults.standard.set(apiBaseURL.trimmingCharacters(in: .whitespacesAndNewlines), forKey: SmartPromptPlaylistService.baseURLDefaultsKey)
        UserDefaults.standard.set(apiModel.trimmingCharacters(in: .whitespacesAndNewlines), forKey: SmartPromptPlaylistService.modelDefaultsKey)
        let key = apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
        if !key.isEmpty {
            try? KeychainSecretStore().set(key, forKey: SmartPromptPlaylistService.apiKeySecretName)
            hasStoredAPIKey = true
            apiKeyInput = ""
        }
    }

    private func generate() async {
        let prompt = promptText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty else { return }
        isGenerating = true
        errorMessage = nil
        savedPlaylistName = nil
        defer { isGenerating = false }

        let service = SmartPromptPlaylistService(secretStore: KeychainSecretStore())
        let plan = await service.buildPlan(prompt: prompt, useExternalAI: useExternalAI && hasStoredAPIKey)
        currentPlan = plan

        var result: [Track] = []
        var seen = Set<String>()
        func appendUnique(_ track: Track) {
            let norm = "\(TrackNormalization.normalizeTitle(track.title))|\(track.artist.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())"
            guard seen.insert(norm).inserted else { return }
            result.append(track)
        }

        // 1. Pull matching local + favorite tracks first
        let pool = env.libraryStore.favorites + env.localLibraryManager.allTracks
        for matched in SmartPlaylistIntentParser.scoreLocalCandidates(pool, plan: plan, limit: 6) {
            appendUnique(matched)
        }

        // 2. Search across official NetEase & QQ providers for each curated query
        let providers: [any MusicSourceProvider] = [
            OfficialCatalogProvider(platform: .wy),
            OfficialCatalogProvider(platform: .tx)
        ]
        for query in plan.searchQueries {
            if result.count >= 24 { break }
            for provider in providers {
                if let page = try? await provider.search(query: query, page: 1, type: .music) {
                    for track in page.tracks.prefix(4) {
                        appendUnique(track)
                        if result.count >= 24 { break }
                    }
                }
                if result.count >= 24 { break }
            }
        }

        generatedTracks = result
        if result.isEmpty {
            errorMessage = "未匹配到合适曲目，请尝试更具体的曲风、歌手或情绪关键词"
        }
    }
}
