import MusicCore
import SwiftUI

struct AddRemoteSourceSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    @State private var kind: RemoteSourceKind = .webdav
    @State private var name = ""
    @State private var baseURLString = ""
    @State private var basePath = "/"
    @State private var username = ""
    @State private var password = ""
    @State private var isTesting = false
    @State private var testStatusMessage: String?
    @State private var testSucceeded = false
    @State private var errorMessage: String?

    private var parsedURL: URL? {
        let trimmed = baseURLString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil else {
            return nil
        }
        return url
    }

    var body: some View {
        NavigationStack {
            ZStack {
                PastelMeshBackground()
                Form {
                Section("服务类型") {
                    Picker("协议", selection: $kind) {
                        ForEach(RemoteSourceKind.allCases, id: \.self) { item in
                            Text(item.displayName).tag(item)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                Section("连接信息") {
                    TextField("显示名称（可选）", text: $name)
                    TextField(
                        kind == .webdav ? "https://nas.example.com" : "https://navidrome.example.com",
                        text: $baseURLString
                    )
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)

                    if kind == .webdav {
                        TextField("基础路径（如 /dav/music）", text: $basePath)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                }

                Section("认证（密码仅存入系统 Keychain）") {
                    TextField("用户名", text: $username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("密码", text: $password)
                }

                Section {
                    Button {
                        Task { await runConnectionTest() }
                    } label: {
                        HStack {
                            Text("测试连接")
                            Spacer()
                            if isTesting {
                                ProgressView()
                            }
                        }
                    }
                    .disabled(parsedURL == nil || isTesting)

                    if let testStatusMessage {
                        Text(testStatusMessage)
                            .font(.footnote)
                            .foregroundStyle(testSucceeded ? Color.green : Color.red)
                    }
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            }
            .navigationTitle("添加远端曲库")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        saveSource()
                    }
                    .disabled(parsedURL == nil)
                }
            }
        }
    }

    private func runConnectionTest() async {
        guard let url = parsedURL else { return }
        isTesting = true
        testStatusMessage = nil
        errorMessage = nil
        defer { isTesting = false }
        do {
            try await env.remoteLibraryManager.testConnection(
                kind: kind,
                baseURL: url,
                basePath: kind == .webdav ? basePath : "/",
                username: username,
                password: password
            )
            testSucceeded = true
            testStatusMessage = "连接成功"
        } catch {
            testSucceeded = false
            testStatusMessage = LogRedactor.redact(error.localizedDescription)
        }
    }

    private func saveSource() {
        guard let url = parsedURL else { return }
        errorMessage = nil
        do {
            _ = try env.remoteLibraryManager.addSource(
                name: name,
                kind: kind,
                baseURL: url,
                basePath: kind == .webdav ? basePath : "/",
                username: username,
                password: password
            )
            dismiss()
        } catch {
            errorMessage = LogRedactor.redact(error.localizedDescription)
        }
    }
}
