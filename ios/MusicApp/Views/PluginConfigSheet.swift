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
}
