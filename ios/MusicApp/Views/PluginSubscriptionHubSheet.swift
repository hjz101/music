import SwiftUI
import MusicCore

struct PluginSubscriptionHubSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    @AppStorage("com.hjz101.music.autoRefreshPluginSubs") private var autoRefreshEnabled = true
    @State private var newSubURL = ""
    @State private var newSubName = ""
    @State private var isRefreshingSubs = false
    @State private var isBenchmarking = false
    @State private var benchmarkResults: [PluginManager.ResolverBenchmarkItem] = []
    @State private var statusMessage: String?
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            ZStack {
                PastelMeshBackground()

                List {
                    Section {
                        TextField("订阅名称（可选，如：主力音源库）", text: $newSubName)
                        TextField("订阅清单 URL（plugins.json 或单个 .js 链接）", text: $newSubURL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)
                        Button {
                            Task { await addAndImportSubscription() }
                        } label: {
                            HStack {
                                Label(isRefreshingSubs ? "正在拉取订阅…" : "添加订阅并拉取音源", systemImage: "plus.circle.fill")
                                Spacer()
                                if isRefreshingSubs { ProgressView().controlSize(.small) }
                            }
                        }
                        .disabled(newSubURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isRefreshingSubs)

                        Toggle("启动时自动检查订阅更新（每 24 小时）", isOn: $autoRefreshEnabled)
                            .tint(AppTheme.accentPrimary)
                    } header: {
                        Text("JS 音源订阅仓库")
                    } footer: {
                        Text("支持 MusicFree / 洛雪兼容的 JSON 订阅源或直链 .js 脚本；更新时自动保留现有启停与变量配置。")
                    }

                    if let statusMessage {
                        Section {
                            Text(statusMessage).font(.caption).foregroundStyle(AppTheme.accentMint)
                        }
                    }
                    if let errorMessage {
                        Section {
                            Text(errorMessage).font(.caption).foregroundStyle(AppTheme.accentRose)
                        }
                    }

                    Section {
                        if env.pluginManager.subscriptions.isEmpty {
                            Text("暂无已保存的订阅地址")
                                .font(.caption)
                                .foregroundStyle(AppTheme.textSecondary)
                        } else {
                            ForEach(env.pluginManager.subscriptions, id: \.urlString) { sub in
                                HStack {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(sub.name.isEmpty ? sub.urlString : sub.name)
                                            .font(.subheadline.weight(.semibold))
                                            .lineLimit(1)
                                        Text(sub.urlString)
                                            .font(.caption2)
                                            .foregroundStyle(AppTheme.textSecondary)
                                            .lineLimit(1)
                                    }
                                    Spacer()
                                    Button("更新") {
                                        Task { await refreshOne(sub.urlString) }
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                    .disabled(isRefreshingSubs)
                                }
                                .swipeActions(edge: .trailing) {
                                    Button(role: .destructive) {
                                        try? env.pluginManager.deleteSubscription(urlString: sub.urlString)
                                    } label: {
                                        Label("删除", systemImage: "trash")
                                    }
                                }
                            }

                            Button {
                                Task { await refreshAll() }
                            } label: {
                                Label("一键检查全部订阅更新", systemImage: "arrow.triangle.2.circlepath")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(isRefreshingSubs)
                        }
                    } header: {
                        Text("已保存订阅（\(env.pluginManager.subscriptions.count)）")
                    }

                    Section {
                        Button {
                            Task { await runBenchmark() }
                        } label: {
                            HStack {
                                Label(isBenchmarking ? "正在逐个测速并排序…" : "批量测速并按延迟自动排序", systemImage: "gauge.with.dots.needle.67percent")
                                Spacer()
                                if isBenchmarking { ProgressView().controlSize(.small) }
                            }
                        }
                        .disabled(isBenchmarking)

                        ForEach(Array(benchmarkResults.enumerated()), id: \.element.id) { idx, item in
                            HStack(spacing: 10) {
                                Text("#\(idx + 1)")
                                    .font(.caption.monospacedDigit().bold())
                                    .foregroundStyle(AppTheme.textTertiary)
                                    .frame(width: 24)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.name)
                                        .font(.subheadline.weight(.semibold))
                                        .lineLimit(1)
                                    Text(item.result.message)
                                        .font(.caption2)
                                        .foregroundStyle(AppTheme.textSecondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                                GlassBadge(
                                    text: item.result.isHealthy ? "\(item.result.latencyMs)ms" : "异常",
                                    tint: latencyTint(item.result)
                                )
                            }
                        }
                    } header: {
                        Text("解析音源测速与优先级自动优化")
                    } footer: {
                        Text("对全部已启用的解析音源进行真实探活测速，自动把可用且延迟最低的音源排到最高优先级。")
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .navigationTitle("音源订阅与测速排序")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }

    private func latencyTint(_ result: SourceHealthResult) -> Color {
        guard result.isHealthy else { return AppTheme.accentRose }
        if result.latencyMs < 600 { return AppTheme.accentMint }
        if result.latencyMs < 1500 { return Color.orange }
        return AppTheme.accentRose
    }

    private func addAndImportSubscription() async {
        let raw = newSubURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: raw) else {
            errorMessage = "请输入有效的 http/https 订阅地址"
            return
        }
        isRefreshingSubs = true
        errorMessage = nil
        statusMessage = nil
        defer { isRefreshingSubs = false }
        do {
            env.pluginManager.saveSubscriptionURL(url, name: newSubName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : newSubName)
            let count = try await env.pluginManager.refreshSubscription(urlString: url.absoluteString)
            newSubURL = ""
            newSubName = ""
            statusMessage = "订阅已保存并同步 \(count) 个音源插件"
        } catch {
            errorMessage = LogRedactor.redact(error.localizedDescription)
        }
    }

    private func refreshOne(_ urlString: String) async {
        isRefreshingSubs = true
        errorMessage = nil
        defer { isRefreshingSubs = false }
        do {
            let count = try await env.pluginManager.refreshSubscription(urlString: urlString)
            statusMessage = "订阅更新完成，共同步 \(count) 个音源"
        } catch {
            errorMessage = LogRedactor.redact(error.localizedDescription)
        }
    }

    private func refreshAll() async {
        isRefreshingSubs = true
        errorMessage = nil
        defer { isRefreshingSubs = false }
        let res = await env.pluginManager.refreshAllSubscriptions()
        statusMessage = "全部订阅检查完毕：更新 \(res.updatedPlugins) 个音源，失败 \(res.failedCount) 个订阅"
    }

    private func runBenchmark() async {
        isBenchmarking = true
        errorMessage = nil
        defer { isBenchmarking = false }
        let results = await env.pluginManager.benchmarkAndSortResolvers()
        benchmarkResults = results
        let healthy = results.filter(\.result.isHealthy).count
        statusMessage = results.isEmpty
            ? "当前没有已启用的解析音源插件"
            : "测速完成：\(healthy)/\(results.count) 个可用，已按响应延迟自动更新播放优先级"
    }
}
