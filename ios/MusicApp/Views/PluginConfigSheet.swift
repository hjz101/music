import MusicCore
import SwiftUI

struct PluginConfigSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    let plugin: InstalledPluginRecord
    @State private var values: [String: String] = [:]
    @State private var savedBanner = false

    private var specs: [PluginUserVariableSpec] {
        plugin.decodedUserVariableSpecs()
    }

    var body: some View {
        NavigationStack {
            ZStack {
                PastelMeshBackground()
                Form {
                Section("插件信息") {
                    LabeledContent("名称", value: plugin.name)
                    LabeledContent("协议", value: plugin.protocolKind.displayBadge)
                    LabeledContent("版本", value: plugin.version)
                    if let author = plugin.author, !author.isEmpty {
                        LabeledContent("作者", value: author)
                    }
                    let platforms = plugin.decodedSupportedPlatforms()
                    if !platforms.isEmpty {
                        LabeledContent("平台", value: platforms.map { $0.uppercased() }.joined(separator: ", "))
                    }
                }

                if plugin.protocolKind == .cr3 {
                    let subItems = env.pluginManager.cr3SubProviders(forPluginId: plugin.pluginId)
                    Section {
                        if !plugin.isEnabled || subItems.isEmpty {
                            Text(plugin.isEnabled ? "当前插件未注册可搜索子平台" : "请先启用此插件以管理子平台开关与顺序")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(Array(subItems.enumerated()), id: \.element.id) { idx, item in
                                HStack(spacing: 10) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack(spacing: 6) {
                                            Text(item.descriptor.name)
                                                .font(.subheadline.weight(.medium))
                                            GlassBadge(
                                                text: item.descriptor.platformCode.code.uppercased(),
                                                tint: AppTheme.accentPrimary
                                            )
                                        }
                                        Text(capabilitySummary(for: item.descriptor.capabilities))
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }

                                    Spacer(minLength: 4)

                                    if subItems.count > 1 {
                                        HStack(spacing: 4) {
                                            Button {
                                                env.pluginManager.moveCR3SubProvider(
                                                    pluginId: plugin.pluginId,
                                                    fromOffsets: IndexSet(integer: idx),
                                                    toOffset: max(0, idx - 1)
                                                )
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
                                                env.pluginManager.moveCR3SubProvider(
                                                    pluginId: plugin.pluginId,
                                                    fromOffsets: IndexSet(integer: idx),
                                                    toOffset: min(subItems.count, idx + 2)
                                                )
                                            } label: {
                                                Image(systemName: "chevron.down")
                                                    .font(.caption2.bold())
                                                    .foregroundStyle(idx < subItems.count - 1 ? AppTheme.textPrimary : AppTheme.textTertiary)
                                                    .frame(width: 26, height: 26)
                                                    .background(AppTheme.surfaceSubtle, in: Circle())
                                            }
                                            .buttonStyle(.plain)
                                            .disabled(idx >= subItems.count - 1)
                                        }
                                    }

                                    Toggle(
                                        "",
                                        isOn: Binding(
                                            get: { item.isEnabled },
                                            set: { enabled in
                                                env.pluginManager.setCR3SubProviderEnabled(
                                                    pluginId: plugin.pluginId,
                                                    providerId: item.id,
                                                    isEnabled: enabled
                                                )
                                            }
                                        )
                                    )
                                    .labelsHidden()
                                    .tint(AppTheme.accentPrimary)
                                }
                            }
                        }
                    } header: {
                        Text("子平台搜索与发现（独立开关 / 排序）")
                    } footer: {
                        Text("关闭不常用的子平台可显著加快聚合搜歌速度并减少重复结果，已收藏或歌单内曲目的播放与歌词不受影响。")
                    }
                }

                if !specs.isEmpty {
                    Section {
                        ForEach(specs, id: \.key) { spec in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(spec.name ?? spec.key)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                SecureField(
                                    spec.hint ?? "输入 \(spec.key)",
                                    text: Binding(
                                        get: { values[spec.key] ?? "" },
                                        set: { values[spec.key] = $0 }
                                    )
                                )
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                            }
                        }
                        Button("保存到 Keychain") {
                            for spec in specs {
                                try? env.pluginManager.setUserVariable(
                                    pluginId: plugin.pluginId,
                                    key: spec.key,
                                    value: values[spec.key] ?? ""
                                )
                            }
                            savedBanner = true
                        }
                        if savedBanner {
                            Text("已安全写入 iOS Keychain")
                                .font(.caption)
                                .foregroundStyle(.green)
                        }
                    } header: {
                        Text("插件变量（userVariables）")
                    }
                }

                Section("脱敏运行日志") {
                    let logs = env.pluginManager.logs(forPluginId: plugin.pluginId)
                    if logs.isEmpty {
                        Text("暂无日志")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(logs.reversed()) { entry in
                            VStack(alignment: .leading, spacing: 2) {
                                Text("[\(entry.level.uppercased())] \(entry.timestamp.formatted(date: .omitted, time: .standard))")
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(entry.level == "error" ? .red : .secondary)
                                Text(entry.message)
                                    .font(.caption.monospaced())
                                    .textSelection(.enabled)
                            }
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            }
            .navigationTitle("插件详情")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .onAppear {
                values = env.pluginManager.userVariables(forPluginId: plugin.pluginId)
            }
        }
    }

    private func capabilitySummary(for caps: SourceCapabilities) -> String {
        var tags: [String] = []
        if caps.contains(.search) { tags.append("搜歌") }
        if caps.contains(.topList) { tags.append("榜单") }
        if caps.contains(.recommendSheets) { tags.append("推荐歌单") }
        if caps.contains(.sheetDetail) { tags.append("歌单详情") }
        if caps.contains(.lyric) { tags.append("歌词") }
        if caps.contains(.resolveMedia) { tags.append("播放直链") }
        return tags.isEmpty ? "基础能力" : tags.joined(separator: " · ")
    }
}
