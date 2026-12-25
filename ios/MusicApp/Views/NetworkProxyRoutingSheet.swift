import MusicCore
import SwiftUI

struct NetworkProxyRoutingSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    @State private var store = NetworkProxyRoutingStore.shared
    @State private var showEditor = false
    @State private var editingRule: NetworkRoutingRule?
    @State private var testURLInput: String = "https://raw.githubusercontent.com/example/plugin/main/index.js"
    @State private var statusBanner: String?

    var body: some View {
        NavigationStack {
            ZStack {
                PastelMeshBackground(
                    artworkURL: env.playerService.currentTrack?.artworkURL,
                    artworkOpacity: 0.14
                )

                List {
                    if let statusBanner {
                        Section {
                            Text(statusBanner)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(AppTheme.accentPrimary)
                                .listRowBackground(AppTheme.surfaceRowActive)
                        }
                    }

                    Section("实时 URL 路由匹配测试") {
                        TextField("输入任意 http/https 链接测试命中规则", text: $testURLInput)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)
                            .font(.caption.monospaced())
                            .listRowBackground(AppTheme.surfaceRow)

                        liveMatchResultView
                            .listRowBackground(AppTheme.surfaceRowActive)
                    }

                    Section("已配置分流规则（\(store.rules.count) 条）") {
                        if store.rules.isEmpty {
                            ContentUnavailableView(
                                "暂无代理或镜像规则",
                                systemImage: "network.badge.shield.half.filled",
                                description: Text("所有请求默认直连。点击右上角 + 或下方预设快速添加分流规则。")
                            )
                            .listRowBackground(Color.clear)
                        } else {
                            ForEach(store.rules) { rule in
                                HStack(spacing: 10) {
                                    VStack(alignment: .leading, spacing: 3) {
                                        HStack(spacing: 6) {
                                            Text(rule.name)
                                                .font(.subheadline.weight(.semibold))
                                                .foregroundStyle(AppTheme.textPrimary)
                                                .lineLimit(1)
                                            Text(rule.proxyKind.displayName)
                                                .font(.caption2.weight(.semibold))
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(AppTheme.accentPrimary.opacity(0.14), in: Capsule())
                                                .foregroundStyle(AppTheme.accentPrimary)
                                        }
                                        Text(ruleSubtitle(rule))
                                            .font(.caption2)
                                            .foregroundStyle(AppTheme.textSecondary)
                                            .lineLimit(2)
                                    }
                                    Spacer()
                                    Toggle("", isOn: Binding(
                                        get: { rule.enabled },
                                        set: { store.toggleRule(id: rule.id, enabled: $0) }
                                    ))
                                    .labelsHidden()
                                    .tint(AppTheme.accentPrimary)
                                }
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    editingRule = rule
                                    showEditor = true
                                }
                                .swipeActions(edge: .trailing) {
                                    Button("删除", role: .destructive) {
                                        store.deleteRule(id: rule.id)
                                    }
                                }
                                .listRowBackground(AppTheme.surfaceRow)
                            }
                        }
                    }

                    Section("一键快速预设") {
                        ForEach(NetworkProxyRoutingStore.quickPresets) { preset in
                            Button {
                                let copy = NetworkRoutingRule(
                                    name: preset.name,
                                    enabled: true,
                                    scope: preset.scope,
                                    hostPattern: preset.hostPattern,
                                    proxyKind: preset.proxyKind,
                                    proxyHost: preset.proxyHost,
                                    proxyPort: preset.proxyPort,
                                    mirrorBaseURL: preset.mirrorBaseURL
                                )
                                store.addRule(copy)
                                statusBanner = "已添加预设「\(preset.name)」，点击条目可修改地址或端口"
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(preset.name)
                                            .font(.subheadline.weight(.medium))
                                            .foregroundStyle(AppTheme.textPrimary)
                                        Text("\(preset.scope.displayName) · \(preset.hostPattern)")
                                            .font(.caption2)
                                            .foregroundStyle(AppTheme.textSecondary)
                                    }
                                    Spacer()
                                    Image(systemName: "plus.circle.fill")
                                        .foregroundStyle(AppTheme.accentPrimary)
                                }
                            }
                            .buttonStyle(.plain)
                            .listRowBackground(AppTheme.surfaceRow)
                        }
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .navigationTitle("代理与镜像分流路由")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        editingRule = nil
                        showEditor = true
                    } label: {
                        Image(systemName: "plus")
                    }
                }
            }
            .sheet(isPresented: $showEditor) {
                NetworkRoutingRuleEditorSheet(existing: editingRule) { saved in
                    if editingRule != nil {
                        store.updateRule(saved)
                        statusBanner = "已更新规则「\(saved.name)」"
                    } else {
                        store.addRule(saved)
                        statusBanner = "已新增规则「\(saved.name)」"
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var liveMatchResultView: some View {
        let trimmed = testURLInput.trimmingCharacters(in: .whitespacesAndNewlines)
        if let url = URL(string: trimmed),
           let scheme = url.scheme?.lowercased(),
           (scheme == "http" || scheme == "https"),
           url.host != nil {
            let decision = store.resolve(for: url)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Image(systemName: decision.isDirect ? "checkmark.circle" : "arrow.triangle.branch")
                        .foregroundStyle(decision.isDirect ? .green : AppTheme.accentPrimary)
                    Text(decision.matchedRuleName.map { "命中规则：\($0)（\(decision.proxyKind.displayName)）" } ?? "未命中规则 · 默认直连")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                }
                if decision.proxyKind == .mirrorDomain {
                    Text("重写后 URL：\(decision.effectiveURL.absoluteString)")
                        .font(.caption2.monospaced())
                        .foregroundStyle(AppTheme.accentPrimary)
                        .textSelection(.enabled)
                } else if let host = decision.proxyHost, let port = decision.proxyPort {
                    Text("出口代理：\(decision.proxyKind.rawValue.uppercased()) \(host):\(port)")
                        .font(.caption2.monospaced())
                        .foregroundStyle(AppTheme.textSecondary)
                }
            }
        } else {
            Text("请输入有效的 http:// 或 https:// URL")
                .font(.caption2)
                .foregroundStyle(.orange)
        }
    }

    private func ruleSubtitle(_ rule: NetworkRoutingRule) -> String {
        let matchDesc = rule.hostPattern.isEmpty ? rule.scope.displayName : "\(rule.scope.displayName) · \(rule.hostPattern)"
        switch rule.proxyKind {
        case .direct:
            return "\(matchDesc) → 直连"
        case .http, .socks5:
            return "\(matchDesc) → \(rule.proxyHost):\(rule.proxyPort)"
        case .mirrorDomain:
            return "\(matchDesc) → \(rule.mirrorBaseURL)"
        }
    }
}

private struct NetworkRoutingRuleEditorSheet: View {
    @Environment(\.dismiss) private var dismiss

    let existing: NetworkRoutingRule?
    let onSave: (NetworkRoutingRule) -> Void

    @State private var name: String
    @State private var enabled: Bool
    @State private var scope: NetworkRouteScope
    @State private var hostPattern: String
    @State private var proxyKind: NetworkProxyKind
    @State private var proxyHost: String
    @State private var proxyPortText: String
    @State private var mirrorBaseURL: String
    @State private var username: String
    @State private var password: String

    init(existing: NetworkRoutingRule?, onSave: @escaping (NetworkRoutingRule) -> Void) {
        self.existing = existing
        self.onSave = onSave
        _name = State(initialValue: existing?.name ?? "")
        _enabled = State(initialValue: existing?.enabled ?? true)
        _scope = State(initialValue: existing?.scope ?? .customHost)
        _hostPattern = State(initialValue: existing?.hostPattern ?? "")
        _proxyKind = State(initialValue: existing?.proxyKind ?? .mirrorDomain)
        _proxyHost = State(initialValue: existing?.proxyHost ?? "127.0.0.1")
        _proxyPortText = State(initialValue: String(existing?.proxyPort ?? 7890))
        _mirrorBaseURL = State(initialValue: existing?.mirrorBaseURL ?? "https://")
        _username = State(initialValue: existing?.username ?? "")
        _password = State(initialValue: existing?.password ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("基本信息") {
                    TextField("规则名称（如 GitHub 镜像）", text: $name)
                    Toggle("启用该规则", isOn: $enabled)
                    Picker("作用范围", selection: $scope) {
                        ForEach(NetworkRouteScope.allCases) { item in
                            Text(item.displayName).tag(item)
                        }
                    }
                    TextField("域名匹配（支持 *.example.com，多个用逗号分隔）", text: $hostPattern)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }

                Section("路由方式") {
                    Picker("代理类型", selection: $proxyKind) {
                        ForEach(NetworkProxyKind.allCases) { kind in
                            Text(kind.displayName).tag(kind)
                        }
                    }

                    switch proxyKind {
                    case .direct:
                        Text("匹配该规则的请求将强制直连，跳过后续规则。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    case .mirrorDomain:
                        TextField("镜像基础地址（https://mirror.example.com）", text: $mirrorBaseURL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)
                    case .http, .socks5:
                        TextField("代理主机（如 127.0.0.1）", text: $proxyHost)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        TextField("代理端口（1 - 65535）", text: $proxyPortText)
                            .keyboardType(.numberPad)
                        TextField("用户名（可选）", text: $username)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        SecureField("密码（可选）", text: $password)
                    }
                }
            }
            .navigationTitle(existing == nil ? "新增分流规则" : "编辑分流规则")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        let port = Int(proxyPortText.trimmingCharacters(in: .whitespaces)) ?? 7890
                        let clampedPort = max(1, min(65535, port))
                        let finalName = name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            ? "\(scope.displayName) · \(proxyKind.displayName)"
                            : name.trimmingCharacters(in: .whitespacesAndNewlines)
                        let rule = NetworkRoutingRule(
                            id: existing?.id ?? UUID().uuidString,
                            name: finalName,
                            enabled: enabled,
                            scope: scope,
                            hostPattern: hostPattern.trimmingCharacters(in: .whitespacesAndNewlines),
                            proxyKind: proxyKind,
                            proxyHost: proxyHost.trimmingCharacters(in: .whitespacesAndNewlines),
                            proxyPort: clampedPort,
                            mirrorBaseURL: mirrorBaseURL.trimmingCharacters(in: .whitespacesAndNewlines),
                            username: username.trimmingCharacters(in: .whitespacesAndNewlines),
                            password: password
                        )
                        onSave(rule)
                        dismiss()
                    }
                }
            }
        }
    }
}
